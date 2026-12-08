// Copyright (c) 2026 Skylance. All rights reserved.
#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>

#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <sched.h>
#include <spawn.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #condition); \
        exit(EXIT_FAILURE); \
    } \
} while (0)
#define OK(call) do { \
    OSStatus status = (call); \
    if (status != noErr) { \
        fprintf(stderr, "FAIL line %d: %s returned %d\n", __LINE__, #call, (int)status); \
        exit(EXIT_FAILURE); \
    } \
} while (0)

#define GLOBAL kAudioObjectPropertyScopeGlobal
#define INPUT kAudioObjectPropertyScopeInput
#define OUTPUT kAudioObjectPropertyScopeOutput

enum { pluginID = 1, deviceID = 2, inputID = 3, outputID = 4 };
enum { blockFrames = 257, longFrames = 20000, lagFrames = 4096 };
static const Float64 rates[] = {16000, 44100, 48000, 96000};
static const UInt32 formatFlags = kAudioFormatFlagIsFloat |
    kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;

static AudioServerPlugInDriverRef driver;
static AudioServerPlugInDriverInterface *api;
static UInt32 requests, deviceChanges, inputChanges, outputChanges, activeChanges;
static UInt64 lastAction;
static bool deferChange;
static Float32 longAudio[longFrames * 2];
static Float32 received[longFrames * 2];

static AudioObjectPropertyAddress address(AudioObjectPropertySelector selector,
                                          AudioObjectPropertyScope scope)
{
    return (AudioObjectPropertyAddress){selector, scope, kAudioObjectPropertyElementMain};
}

static UInt32 propertySize(AudioObjectID id, AudioObjectPropertyAddress addr)
{
    UInt32 size = UINT32_MAX;
    OK(api->GetPropertyDataSize(driver, id, 0, &addr, 0, NULL, &size));
    return size;
}

static void get(AudioObjectID id, AudioObjectPropertyAddress addr, void *data, UInt32 size)
{
    UInt32 actual = UINT32_MAX;
    CHECK(api->HasProperty(driver, id, 0, &addr));
    CHECK(propertySize(id, addr) == size);
    OK(api->GetPropertyData(driver, id, 0, &addr, 0, NULL, size, &actual, data));
    CHECK(actual == size);
}

static UInt32 getUInt(AudioObjectID id, AudioObjectPropertySelector selector,
                      AudioObjectPropertyScope scope)
{
    UInt32 value;
    get(id, address(selector, scope), &value, sizeof(value));
    return value;
}

static Float64 getRate(void)
{
    Float64 rate;
    get(deviceID, address(kAudioDevicePropertyNominalSampleRate, GLOBAL), &rate, sizeof(rate));
    return rate;
}

static OSStatus set(AudioObjectID id, AudioObjectPropertySelector selector,
                    const void *data, UInt32 size)
{
    AudioObjectPropertyAddress addr = address(selector, GLOBAL);
    return api->SetPropertyData(driver, id, 0, &addr, 0, NULL, size, data);
}

static void setActive(AudioObjectID id, UInt32 active)
{
    OK(set(id, kAudioStreamPropertyIsActive, &active, sizeof(active)));
}

static void setRate(Float64 rate)
{
    OK(set(deviceID, kAudioDevicePropertyNominalSampleRate, &rate, sizeof(rate)));
    CHECK(getRate() == rate);
}

static void expectSettable(AudioObjectID id, AudioObjectPropertySelector selector, Boolean expected)
{
    AudioObjectPropertyAddress addr = address(selector, GLOBAL);
    Boolean settable = !expected;
    OK(api->IsPropertySettable(driver, id, 0, &addr, &settable));
    CHECK(settable == expected);
}

static void expectString(AudioObjectID id, AudioObjectPropertySelector selector, CFStringRef expected)
{
    CFStringRef value;
    get(id, address(selector, GLOBAL), &value, sizeof(value));
    CHECK(value != NULL && CFEqual(value, expected));
    CFRelease(value);
}

static void expectIDs(AudioObjectID id, AudioObjectPropertySelector selector,
                      AudioObjectPropertyScope scope, const AudioObjectID *expected, UInt32 count)
{
    AudioObjectID value[2] = {0, 0};
    UInt32 size = count * sizeof(value[0]);
    get(id, address(selector, scope), value, size);
    CHECK(count == 0 || memcmp(value, expected, size) == 0);
}

static void expectFormat(AudioStreamBasicDescription format, Float64 rate)
{
    CHECK(format.mSampleRate == rate);
    CHECK(format.mFormatID == kAudioFormatLinearPCM && format.mFormatFlags == formatFlags);
    CHECK(format.mBytesPerPacket == 8 && format.mFramesPerPacket == 1);
    CHECK(format.mBytesPerFrame == 8 && format.mChannelsPerFrame == 2);
    CHECK(format.mBitsPerChannel == 32 && format.mReserved == 0);
}

static AudioStreamBasicDescription getFormat(AudioObjectID id, AudioObjectPropertySelector selector)
{
    AudioStreamBasicDescription format;
    get(id, address(selector, GLOBAL), &format, sizeof(format));
    return format;
}

static OSStatus propertiesChanged(AudioServerPlugInHostRef host, AudioObjectID id, UInt32 count,
                                  const AudioObjectPropertyAddress *changes)
{
    (void)host;
    for (UInt32 index = 0; index < count; ++index) {
        CHECK(changes[index].mScope == GLOBAL);
        CHECK(changes[index].mElement == kAudioObjectPropertyElementMain);
    }
    if (id == deviceID && count == 1 && changes[0].mSelector == kAudioDevicePropertyNominalSampleRate) {
        ++deviceChanges;
    } else if ((id == inputID || id == outputID) && count == 2) {
        const UInt32 first = changes[0].mSelector;
        const UInt32 second = changes[1].mSelector;
        CHECK((first == kAudioStreamPropertyVirtualFormat && second == kAudioStreamPropertyPhysicalFormat) ||
              (first == kAudioStreamPropertyPhysicalFormat && second == kAudioStreamPropertyVirtualFormat));
        if (id == inputID)
            ++inputChanges;
        else
            ++outputChanges;
    } else if ((id == inputID || id == outputID) && count == 1) {
        CHECK(changes[0].mSelector == kAudioStreamPropertyIsActive);
        ++activeChanges;
    }
    return noErr;
}

static OSStatus requestChange(AudioServerPlugInHostRef host, AudioObjectID id, UInt64 action, void *info)
{
    (void)host;
    CHECK(id == deviceID && info == NULL);
    CHECK(action == 16000 || action == 44100 || action == 48000 || action == 96000);
    ++requests;
    lastAction = action;
    return deferChange ? noErr : api->PerformDeviceConfigurationChange(driver, id, action, info);
}

static const AudioServerPlugInHostInterface host = {
    .PropertiesChanged = propertiesChanged,
    .RequestDeviceConfigurationChange = requestChange,
};

typedef void *(*Factory)(CFAllocatorRef, CFUUIDRef);

static CFPlugInRef testFactory(const char *path)
{
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(kCFAllocatorDefault, (const UInt8 *)path,
                                                          (CFIndex)strlen(path), true);
    CHECK(url != NULL);
    CFPlugInRef plugin = CFPlugInCreate(kCFAllocatorDefault, url);
    CFRelease(url);
    CHECK(plugin != NULL);
    CFBundleRef bundle = CFPlugInGetBundle(plugin);
    CHECK(bundle != NULL);
    CFStringRef identifier = CFBundleGetIdentifier(bundle);
    CHECK(identifier != NULL && CFEqual(identifier, CFSTR("cc.skylance.audio.virtual-mic")));
    CFUUIDRef factoryID = CFUUIDCreateFromString(kCFAllocatorDefault,
                                               CFSTR("258705E6-186C-4871-936D-FCBCABF135A4"));
    CHECK(factoryID != NULL);
    CFArrayRef factories = CFPlugInFindFactoriesForPlugInTypeInPlugIn(kAudioServerPlugInTypeUUID, plugin);
    CHECK(factories != NULL && CFArrayGetCount(factories) == 1);
    CHECK(CFEqual(CFArrayGetValueAtIndex(factories, 0), factoryID));
    CFRelease(factories);
    driver = CFPlugInInstanceCreate(kCFAllocatorDefault, factoryID, kAudioServerPlugInTypeUUID);
    CHECK(driver != NULL && *driver != NULL);
    api = *driver;
    CHECK(api->_reserved == NULL);
    Factory factory = (Factory)CFBundleGetFunctionPointerForName(bundle, CFSTR("SkylanceVirtualMicCreate"));
    CHECK(factory != NULL);
    CHECK(factory(kCFAllocatorDefault, IUnknownUUID) == NULL);
    CHECK(factory(kCFAllocatorDefault, NULL) == NULL);
    CHECK(factory(kCFAllocatorDefault, kAudioServerPlugInTypeUUID) == driver);
    CFUUIDRef interfaces[] = {IUnknownUUID, kAudioServerPlugInDriverInterfaceUUID};
    for (unsigned i = 0; i < 2; ++i) {
        void *result = NULL;
        CHECK(api->QueryInterface(driver, CFUUIDGetUUIDBytes(interfaces[i]), &result) == S_OK);
        CHECK(result == driver);
    }
    void *result = driver;
    CHECK(api->QueryInterface(driver, CFUUIDGetUUIDBytes(factoryID), &result) == E_NOINTERFACE);
    CHECK(result == NULL);
    CHECK(api->AddRef(driver) == 5 && api->Release(driver) == 4);
    for (UInt32 refs = 3; refs > 0; --refs)
        CHECK(api->Release(driver) == refs);
    CHECK(api->Release(driver) == 0 && api->Release(driver) == 0);
    CHECK(factory(kCFAllocatorDefault, kAudioServerPlugInTypeUUID) == driver);
    OK(api->Initialize(driver, &host));
    CFRelease(factoryID);
    return plugin;
}

static void testPlugIn(void)
{
    const AudioObjectID dev = deviceID;
    CHECK(getUInt(pluginID, kAudioObjectPropertyBaseClass, GLOBAL) == kAudioObjectClassID);
    CHECK(getUInt(pluginID, kAudioObjectPropertyClass, GLOBAL) == kAudioPlugInClassID);
    CHECK(getUInt(pluginID, kAudioObjectPropertyOwner, GLOBAL) == kAudioObjectUnknown);
    expectString(pluginID, kAudioObjectPropertyManufacturer, CFSTR("Skylance"));
    expectIDs(pluginID, kAudioObjectPropertyOwnedObjects, GLOBAL, &dev, 1);
    expectIDs(pluginID, kAudioPlugInPropertyDeviceList, GLOBAL, &dev, 1);
    expectString(pluginID, kAudioPlugInPropertyResourceBundle, CFSTR(""));
    expectIDs(pluginID, kAudioObjectPropertyCustomPropertyInfoList, GLOBAL, NULL, 0);
    AudioObjectPropertyAddress owned = address(kAudioObjectPropertyOwnedObjects, INPUT);
    CHECK(!api->HasProperty(driver, pluginID, 0, &owned));

    AudioObjectPropertyAddress translate = address(kAudioPlugInPropertyTranslateUIDToDevice, GLOBAL);
    const CFStringRef uids[] = {CFSTR("cc.skylance.audio.virtual-mic.device"), CFSTR("other.device")};
    const AudioObjectID expected[] = {deviceID, kAudioObjectUnknown};
    for (unsigned i = 0; i < 2; ++i) {
        AudioObjectID found = UINT32_MAX;
        UInt32 size;
        OK(api->GetPropertyDataSize(driver, pluginID, 0, &translate, sizeof(uids[i]), &uids[i], &size));
        CHECK(size == sizeof(found));
        OK(api->GetPropertyData(driver, pluginID, 0, &translate, sizeof(uids[i]), &uids[i],
                                size, &size, &found));
        CHECK(found == expected[i] && size == sizeof(found));
    }
}

static void testDevice(void)
{
    const struct { AudioObjectPropertySelector selector; UInt32 expected; } properties[] = {
        {kAudioObjectPropertyBaseClass, kAudioObjectClassID},
        {kAudioObjectPropertyClass, kAudioDeviceClassID},
        {kAudioObjectPropertyOwner, pluginID},
        {kAudioDevicePropertyTransportType, kAudioDeviceTransportTypeVirtual},
        {kAudioDevicePropertyClockDomain, 0},
        {kAudioDevicePropertyDeviceIsAlive, 1},
        {kAudioDevicePropertyDeviceIsRunning, 0},
        {kAudioDevicePropertyLatency, 0},
        {kAudioDevicePropertySafetyOffset, 64},
        {kAudioDevicePropertyIsHidden, 0},
        {kAudioDevicePropertyZeroTimeStampPeriod, lagFrames},
        {kAudioDevicePropertyClockAlgorithm, kAudioDeviceClockAlgorithmSimpleIIR},
        {kAudioDevicePropertyClockIsStable, 1},
    };
    for (size_t i = 0; i < sizeof(properties) / sizeof(properties[0]); ++i)
        CHECK(getUInt(deviceID, properties[i].selector, GLOBAL) == properties[i].expected);
    expectString(deviceID, kAudioObjectPropertyName, CFSTR("Skylance Remote Mic"));
    expectString(deviceID, kAudioObjectPropertyManufacturer, CFSTR("Skylance"));
    expectString(deviceID, kAudioDevicePropertyDeviceUID, CFSTR("cc.skylance.audio.virtual-mic.device"));
    expectString(deviceID, kAudioDevicePropertyModelUID, CFSTR("cc.skylance.audio.virtual-mic.model"));
    const AudioObjectID dev = deviceID;
    expectIDs(deviceID, kAudioDevicePropertyRelatedDevices, GLOBAL, &dev, 1);
    expectIDs(deviceID, kAudioObjectPropertyControlList, GLOBAL, NULL, 0);
    expectIDs(deviceID, kAudioObjectPropertyCustomPropertyInfoList, GLOBAL, NULL, 0);
    CHECK(getRate() == 48000);
    expectSettable(deviceID, kAudioDevicePropertyNominalSampleRate, true);
    expectSettable(deviceID, kAudioObjectPropertyName, false);

    AudioValueRange supported[4];
    get(deviceID, address(kAudioDevicePropertyAvailableNominalSampleRates, GLOBAL), supported, sizeof(supported));
    for (unsigned i = 0; i < 4; ++i)
        CHECK(supported[i].mMinimum == rates[i] && supported[i].mMaximum == rates[i]);

    const AudioObjectID streams[] = {inputID, outputID};
    const AudioObjectPropertyScope scopes[] = {GLOBAL, INPUT, OUTPUT};
    for (unsigned i = 0; i < 3; ++i) {
        AudioObjectPropertyScope scope = scopes[i];
        const AudioObjectID *list = streams + (scope == OUTPUT);
        CHECK(getUInt(deviceID, kAudioDevicePropertyDeviceCanBeDefaultDevice, scope) == (scope == INPUT));
        CHECK(getUInt(deviceID, kAudioDevicePropertyDeviceCanBeDefaultSystemDevice, scope) == (scope == INPUT));
        expectIDs(deviceID, kAudioDevicePropertyStreams, scope, list, scope == GLOBAL ? 2 : 1);
        expectIDs(deviceID, kAudioObjectPropertyOwnedObjects, scope, list, scope == GLOBAL ? 2 : 1);
        if (scope == GLOBAL)
            continue;
        UInt32 stereo[2];
        get(deviceID, address(kAudioDevicePropertyPreferredChannelsForStereo, scope), stereo, sizeof(stereo));
        CHECK(stereo[0] == 1 && stereo[1] == 2);
        enum { layoutBytes = offsetof(AudioChannelLayout, mChannelDescriptions) + 2 * sizeof(AudioChannelDescription) };
        unsigned char layout[layoutBytes];
        get(deviceID, address(kAudioDevicePropertyPreferredChannelLayout, scope), layout, sizeof(layout));
        AudioChannelLayout header;
        AudioChannelDescription channels[2];
        memcpy(&header, layout, offsetof(AudioChannelLayout, mChannelDescriptions));
        memcpy(channels, layout + offsetof(AudioChannelLayout, mChannelDescriptions), sizeof(channels));
        CHECK(header.mChannelLayoutTag == kAudioChannelLayoutTag_UseChannelDescriptions);
        CHECK(header.mChannelBitmap == 0 && header.mNumberChannelDescriptions == 2);
        CHECK(channels[0].mChannelLabel == kAudioChannelLabel_Left);
        CHECK(channels[1].mChannelLabel == kAudioChannelLabel_Right);
    }
}

static void testStreams(void)
{
    for (AudioObjectID id = inputID; id <= outputID; ++id) {
        const bool input = id == inputID;
        CHECK(getUInt(id, kAudioObjectPropertyBaseClass, GLOBAL) == kAudioObjectClassID);
        CHECK(getUInt(id, kAudioObjectPropertyClass, GLOBAL) == kAudioStreamClassID);
        CHECK(getUInt(id, kAudioObjectPropertyOwner, GLOBAL) == deviceID);
        expectString(id, kAudioObjectPropertyName,
                     input ? CFSTR("Skylance Remote Mic Input") : CFSTR("Skylance Remote Mic Output"));
        CHECK(getUInt(id, kAudioStreamPropertyDirection, GLOBAL) == input);
        UInt32 terminal = getUInt(id, kAudioStreamPropertyTerminalType, GLOBAL);
        CHECK(terminal == (input ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeLine));
        CHECK(getUInt(id, kAudioStreamPropertyStartingChannel, GLOBAL) == 1);
        CHECK(getUInt(id, kAudioStreamPropertyLatency, GLOBAL) == 0);
        CHECK(getUInt(id, kAudioStreamPropertyIsActive, GLOBAL) == 1);
        expectSettable(id, kAudioStreamPropertyIsActive, true);
        expectSettable(id, kAudioStreamPropertyDirection, false);
        UInt32 before = activeChanges;
        setActive(id, 0);
        CHECK(getUInt(id, kAudioStreamPropertyIsActive, GLOBAL) == 0);
        setActive(id, 1);
        CHECK(getUInt(id, kAudioStreamPropertyIsActive, GLOBAL) == 1 && activeChanges == before + 2);
        const AudioObjectPropertySelector selectors[] = {kAudioStreamPropertyVirtualFormat,
                                                        kAudioStreamPropertyPhysicalFormat};
        for (unsigned i = 0; i < 2; ++i) {
            expectFormat(getFormat(id, selectors[i]), 48000);
            expectSettable(id, selectors[i], true);
        }
        const AudioObjectPropertySelector lists[] = {kAudioStreamPropertyAvailableVirtualFormats,
                                                    kAudioStreamPropertyAvailablePhysicalFormats};
        for (unsigned i = 0; i < 2; ++i) {
            AudioStreamRangedDescription formats[4];
            get(id, address(lists[i], GLOBAL), formats, sizeof(formats));
            for (unsigned j = 0; j < 4; ++j) {
                expectFormat(formats[j].mFormat, rates[j]);
                CHECK(formats[j].mSampleRateRange.mMinimum == rates[j]);
                CHECK(formats[j].mSampleRateRange.mMaximum == rates[j]);
            }
        }
    }
}

static void expectTruncated(AudioObjectID id, AudioObjectPropertyAddress addr, UInt32 element,
                            const void *expected)
{
    unsigned char data[sizeof(AudioStreamRangedDescription) * 2];
    UInt32 actual = UINT32_MAX;
    memset(data, 0xA7, sizeof(data));
    OK(api->GetPropertyData(driver, id, 0, &addr, 0, NULL, element * 2 - 1, &actual, data));
    CHECK(actual == element && memcmp(data, expected, element) == 0);
    for (size_t i = element; i < sizeof(data); ++i)
        CHECK(data[i] == 0xA7);
    OK(api->GetPropertyData(driver, id, 0, &addr, 0, NULL, element - 1, &actual, data));
    CHECK(actual == 0);
}

static void testBoundaries(void)
{
    AudioObjectPropertyAddress addr = address(kAudioDevicePropertyNominalSampleRate, GLOBAL);
    UInt32 size;
    Float64 value = 77;
    void *volatile missing = NULL; // Exercise the required guards against a malformed host call.
    CHECK(api->GetPropertyData(driver, deviceID, 0, &addr, 0, NULL, sizeof(value) - 1, &size, &value)
          == kAudioHardwareBadPropertySizeError && value == 77);
    CHECK(api->GetPropertyData(driver, deviceID, 0, &addr, 0, NULL, sizeof(value), &size, missing)
          == kAudioHardwareIllegalOperationError);
    CHECK(api->GetPropertyData(driver, deviceID, 0, &addr, 0, NULL, sizeof(value), missing, &value)
          == kAudioHardwareIllegalOperationError);
    CHECK(api->GetPropertyData(driver, 999, 0, &addr, 0, NULL, sizeof(value), &size, &value)
          == kAudioHardwareBadObjectError);
    CHECK(api->GetPropertyDataSize(driver, 999, 0, &addr, 0, NULL, &size) == kAudioHardwareBadObjectError);
    CHECK(set(deviceID, addr.mSelector, &value, sizeof(value) - 1) == kAudioHardwareBadPropertySizeError);
    addr.mSelector = 0;
    Boolean settable;
    CHECK(!api->HasProperty(driver, deviceID, 0, &addr));
    CHECK(api->IsPropertySettable(driver, deviceID, 0, &addr, &settable) == kAudioHardwareUnknownPropertyError);
    CHECK(api->GetPropertyData(driver, deviceID, 0, &addr, 0, NULL, sizeof(value), &size, &value)
          == kAudioHardwareUnknownPropertyError);
    CHECK(set(deviceID, addr.mSelector, &value, sizeof(value)) == kAudioHardwareUnknownPropertyError);

    const AudioObjectID input = inputID;
    expectTruncated(deviceID, address(kAudioDevicePropertyStreams, GLOBAL), sizeof(input), &input);
    expectTruncated(deviceID, address(kAudioObjectPropertyOwnedObjects, GLOBAL), sizeof(input), &input);
    const AudioValueRange rate = {16000, 16000};
    expectTruncated(deviceID, address(kAudioDevicePropertyAvailableNominalSampleRates, GLOBAL), sizeof(rate), &rate);
    AudioStreamRangedDescription first = {
        .mFormat = {16000, kAudioFormatLinearPCM, formatFlags, 8, 1, 8, 2, 32, 0},
        .mSampleRateRange = {16000, 16000},
    };
    expectTruncated(inputID, address(kAudioStreamPropertyAvailableVirtualFormats, GLOBAL), sizeof(first), &first);
    expectTruncated(outputID, address(kAudioStreamPropertyAvailablePhysicalFormats, GLOBAL), sizeof(first), &first);
    const UInt32 left = 1;
    expectTruncated(deviceID, address(kAudioDevicePropertyPreferredChannelsForStereo, INPUT), sizeof(left), &left);
    AudioObjectPropertyAddress devices = address(kAudioPlugInPropertyDeviceList, GLOBAL);
    OK(api->GetPropertyData(driver, pluginID, 0, &devices, 0, NULL, 3, &size, &value));
    CHECK(size == 0 && value == 77);
}

static void testClients(void)
{
    const AudioServerPlugInClientInfo client = {.mClientID = 1};
    AudioObjectID newDevice;
    CFDictionaryRef description = CFDictionaryCreate(kCFAllocatorDefault, NULL, NULL, 0, NULL, NULL);
    CHECK(description != NULL);
    CHECK(api->CreateDevice(driver, description, &client, &newDevice) == kAudioHardwareUnsupportedOperationError);
    CFRelease(description);
    CHECK(api->DestroyDevice(driver, deviceID) == kAudioHardwareUnsupportedOperationError);
    OK(api->AddDeviceClient(driver, deviceID, &client));
    OK(api->StopIO(driver, deviceID, 1));
    OK(api->StartIO(driver, deviceID, 1));
    OK(api->StartIO(driver, deviceID, 2));
    CHECK(getUInt(deviceID, kAudioDevicePropertyDeviceIsRunning, GLOBAL) == 1);
    OK(api->StopIO(driver, deviceID, 1));
    CHECK(getUInt(deviceID, kAudioDevicePropertyDeviceIsRunning, GLOBAL) == 1);
    OK(api->StopIO(driver, deviceID, 2));
    OK(api->StopIO(driver, deviceID, 2));
    CHECK(getUInt(deviceID, kAudioDevicePropertyDeviceIsRunning, GLOBAL) == 0);
    OK(api->RemoveDeviceClient(driver, deviceID, &client));
}

static void testClock(void)
{
    Float64 sample1, sample2;
    UInt64 time1, time2, seed1, seed2;
    OK(api->StartIO(driver, deviceID, 1));
    OK(api->GetZeroTimeStamp(driver, deviceID, 1, &sample1, &time1, &seed1));
    OK(api->StartIO(driver, deviceID, 2));
    const struct timespec wait = {0, 120000000};
    CHECK(nanosleep(&wait, NULL) == 0);
    OK(api->GetZeroTimeStamp(driver, deviceID, 1, &sample2, &time2, &seed2));
    CHECK(sample2 > sample1 && time2 > time1 && seed1 == seed2);
    CHECK(fmod(sample1, lagFrames) == 0 && fmod(sample2, lagFrames) == 0);
    CHECK(time2 <= mach_absolute_time());
    mach_timebase_info_data_t timebase;
    CHECK(mach_timebase_info(&timebase) == KERN_SUCCESS);
    double ticksPerFrame = 1e9 * (double)timebase.denom / timebase.numer / 48000;
    CHECK(fabs((double)(time2 - time1) - (sample2 - sample1) * ticksPerFrame) <= 1);
    OK(api->StopIO(driver, deviceID, 2));
    OK(api->StopIO(driver, deviceID, 1));
    setRate(16000);
    OK(api->GetZeroTimeStamp(driver, deviceID, 1, &sample2, &time2, &seed2));
    CHECK(seed2 > seed1 && time2 > time1);
    setRate(48000);
    OK(api->StartIO(driver, deviceID, 1));
    OK(api->GetZeroTimeStamp(driver, deviceID, 1, &sample1, &time1, &seed1));
    CHECK(seed1 > seed2 && time1 >= time2);
    OK(api->StopIO(driver, deviceID, 1));
}

static void audioIO(UInt32 operation, Float64 sample, UInt32 frames, Float32 *buffer)
{
    const bool read = operation == kAudioServerPlugInIOOperationReadInput;
    const AudioServerPlugInIOCycleInfo cycle = {
        .mInputTime = {.mSampleTime = read ? sample : sample - 23, .mFlags = kAudioTimeStampSampleTimeValid},
        .mOutputTime = {.mSampleTime = read ? sample + 17 : sample, .mFlags = kAudioTimeStampSampleTimeValid},
    };
    OK(api->DoIOOperation(driver, deviceID, read ? inputID : outputID, 1, operation, frames,
                          &cycle, buffer, NULL));
}

static void writeAudio(Float64 sample, UInt32 frames, Float32 *buffer)
{
    audioIO(kAudioServerPlugInIOOperationWriteMix, sample, frames, buffer);
}

static void readAudio(Float64 sample, UInt32 frames, Float32 *buffer)
{
    audioIO(kAudioServerPlugInIOOperationReadInput, sample, frames, buffer);
}

static void sine(Float32 *buffer, UInt32 frames, UInt32 start)
{
    for (UInt32 i = 0; i < frames; ++i) {
        const double phase = (2.0 * 3.14159265358979323846 * 440.0 / 48000.0) * (start + i);
        buffer[2 * i] = (Float32)sin(phase);
        buffer[2 * i + 1] = (Float32)cos(phase);
    }
}

static void equalAudio(const Float32 *actual, const Float32 *expected, UInt32 frames)
{
    CHECK(memcmp(actual, expected, (size_t)frames * 2 * sizeof(*actual)) == 0);
}

static void silent(const Float32 *audio, UInt32 frames)
{
    for (UInt32 i = 0; i < 2 * frames; ++i)
        CHECK(audio[i] == 0.0f && !signbit(audio[i]));
}

static void testOrder(bool writeFirst)
{
    const UInt32 operations[] = {kAudioServerPlugInIOOperationReadInput, kAudioServerPlugInIOOperationWriteMix,
                                 kAudioServerPlugInIOOperationMixOutput, kAudioServerPlugInIOOperationProcessOutput};
    const AudioServerPlugInIOCycleInfo cycle = {0};
    for (unsigned i = 0; i < 4; ++i) {
        Boolean will, inPlace;
        OK(api->WillDoIOOperation(driver, deviceID, 1, operations[i], &will, &inPlace));
        CHECK(will == (i < 2) && inPlace);
    }
    OK(api->StartIO(driver, deviceID, 1));
    OK(api->BeginIOOperation(driver, deviceID, 1, operations[0], blockFrames, &cycle));
    Float32 signal[blockFrames * 2];
    for (UInt32 i = 0; i < 8; ++i) {
        UInt32 sample = i * blockFrames;
        sine(signal, blockFrames, sample);
        if (writeFirst)
            writeAudio(sample, blockFrames, signal);
        readAudio(sample, blockFrames, received);
        if (writeFirst) {
            equalAudio(received, signal, blockFrames);
        } else {
            if (i == 0) {
                silent(received, blockFrames);
            } else {
                Float32 previous[blockFrames * 2];
                sine(previous, blockFrames, sample - blockFrames);
                equalAudio(received, previous, blockFrames);
            }
            writeAudio(sample, blockFrames, signal);
        }
    }
    OK(api->EndIOOperation(driver, deviceID, 1, operations[0], blockFrames, &cycle));
    OK(api->StopIO(driver, deviceID, 1));
}

static void testSilence(void)
{
    OK(api->StartIO(driver, deviceID, 1));
    sine(longAudio, blockFrames, 0);
    writeAudio(0, blockFrames, longAudio);
    readAudio(0, blockFrames + 11, received);
    equalAudio(received, longAudio, blockFrames);
    silent(received + blockFrames * 2, 11);
    writeAudio(0, 0, longAudio);
    writeAudio(0, blockFrames, NULL);
    readAudio(0, 0, received);
    readAudio(0, blockFrames, NULL);
    for (UInt32 i = 1; i < 70; ++i) {
        readAudio(i * blockFrames, blockFrames, received);
        silent(received, blockFrames);
    }
    OK(api->StopIO(driver, deviceID, 1));
}

static atomic_bool writerRunning;

static void *writeConcurrently(void *unused)
{
    (void)unused;
    enum { batch = 97, iterations = 5000 };
    Float32 signal[batch * 2];
    for (UInt32 i = 0; i < iterations; ++i) {
        for (UInt32 j = 0; j < batch; ++j) {
            signal[2 * j] = (Float32)(1 + i * batch + j);
            signal[2 * j + 1] = -signal[2 * j];
        }
        writeAudio(i * batch, batch, signal);
        if (i % 16 == 0)
            sched_yield();
    }
    atomic_store(&writerRunning, false);
    return NULL;
}

static void testWrapAndLongWrite(void)
{
    OK(api->StartIO(driver, deviceID, 1));
    for (UInt32 i = 0; i < 300; ++i) {
        UInt32 sample = i * blockFrames;
        sine(longAudio, blockFrames, sample);
        writeAudio(sample, blockFrames, longAudio);
        readAudio(sample, blockFrames, received);
        equalAudio(received, longAudio, blockFrames);
    }
    sine(longAudio, longFrames, 300 * blockFrames);
    writeAudio(300 * blockFrames, longFrames, longAudio);
    readAudio(300 * blockFrames, lagFrames + 113, received);
    equalAudio(received, longAudio + 2 * (longFrames - lagFrames), lagFrames);
    silent(received + 2 * lagFrames, 113);
    OK(api->StopIO(driver, deviceID, 1));

    OK(api->StartIO(driver, deviceID, 1));
    writeAudio(0, 3000, longAudio);
    readAudio(0, blockFrames, received);
    equalAudio(received, longAudio + 2 * (3000 - blockFrames), blockFrames);
    OK(api->StopIO(driver, deviceID, 1));

    OK(api->StartIO(driver, deviceID, 1));
    pthread_t writer;
    atomic_store(&writerRunning, true);
    CHECK(pthread_create(&writer, NULL, writeConcurrently, NULL) == 0);
    Float32 last = 0;
    UInt32 cycle = 0;
    do {
        readAudio((Float64)cycle++ * blockFrames, blockFrames, received);
        bool tail = false;
        for (UInt32 i = 0; i < blockFrames; ++i) {
            const Float32 left = received[i * 2];
            const Float32 right = received[i * 2 + 1];
            if (left == 0) {
                CHECK(right == 0);
                tail = true;
            } else {
                CHECK(!tail && left > last && right == -left);
                if (i > 0)
                    CHECK(left == last + 1);
                last = left;
            }
        }
        if (cycle % 32 == 0)
            sched_yield();
    } while (atomic_load(&writerRunning) || last < 5000 * 97);
    CHECK(pthread_join(writer, NULL) == 0);
    OK(api->StopIO(driver, deviceID, 1));
}

static void testCache(void)
{
    OK(api->StartIO(driver, deviceID, 1));
    sine(longAudio, 3 * blockFrames, 0);
    writeAudio(0, 3 * blockFrames, longAudio);
    readAudio(10, blockFrames, received);
    equalAudio(received, longAudio, blockFrames);
    readAudio(10, blockFrames, received);
    equalAudio(received, longAudio, blockFrames);
    readAudio(10, blockFrames + 1, received);
    equalAudio(received, longAudio + 2 * blockFrames, blockFrames + 1);
    readAudio(11, blockFrames, received);
    equalAudio(received, longAudio + 2 * (2 * blockFrames + 1), blockFrames - 1);
    silent(received + 2 * (blockFrames - 1), 1);
    OK(api->StopIO(driver, deviceID, 1));
}

static void testInactive(void)
{
    OK(api->StartIO(driver, deviceID, 1));
    sine(longAudio, 2 * blockFrames, 0);
    writeAudio(0, 2 * blockFrames, longAudio);
    readAudio(0, blockFrames, received);
    equalAudio(received, longAudio, blockFrames);
    setActive(inputID, 0);
    readAudio(0, blockFrames, received);
    silent(received, blockFrames);
    setActive(inputID, 1);
    readAudio(0, blockFrames, received);
    equalAudio(received, longAudio + 2 * blockFrames, blockFrames);
    setActive(outputID, 0);
    writeAudio(blockFrames, blockFrames, longAudio);
    readAudio(blockFrames, blockFrames, received);
    silent(received, blockFrames);
    setActive(outputID, 1);
    writeAudio(2 * blockFrames, blockFrames, longAudio);
    readAudio(2 * blockFrames, blockFrames, received);
    equalAudio(received, longAudio, blockFrames);
    OK(api->StopIO(driver, deviceID, 1));
}

static void testRateChanges(void)
{
    UInt32 initialRequests = requests;
    UInt32 initialDevice = deviceChanges, initialInput = inputChanges, initialOutput = outputChanges;
    OK(api->StartIO(driver, deviceID, 1));
    sine(longAudio, 2 * blockFrames, 0);
    writeAudio(0, 2 * blockFrames, longAudio);
    readAudio(0, blockFrames, received);
    equalAudio(received, longAudio, blockFrames);
    setRate(16000);
    readAudio(0, blockFrames, received);
    silent(received, blockFrames);

    AudioStreamBasicDescription format = getFormat(inputID, kAudioStreamPropertyVirtualFormat);
    format.mSampleRate = 44100;
    OK(set(inputID, kAudioStreamPropertyVirtualFormat, &format, sizeof(format)));
    CHECK(getRate() == 44100);
    expectFormat(getFormat(outputID, kAudioStreamPropertyPhysicalFormat), 44100);
    format.mSampleRate = 96000;
    OK(set(outputID, kAudioStreamPropertyPhysicalFormat, &format, sizeof(format)));
    CHECK(getRate() == 96000);
    expectFormat(getFormat(inputID, kAudioStreamPropertyVirtualFormat), 96000);
    setRate(48000);
    expectFormat(getFormat(inputID, kAudioStreamPropertyPhysicalFormat), 48000);
    expectFormat(getFormat(outputID, kAudioStreamPropertyVirtualFormat), 48000);
    CHECK(requests == initialRequests + 4);
    CHECK(deviceChanges == initialDevice + 4 && inputChanges == initialInput + 4 && outputChanges == initialOutput + 4);

    Float64 invalid = 12345;
    CHECK(set(deviceID, kAudioDevicePropertyNominalSampleRate, &invalid, sizeof(invalid)) ==
          kAudioDeviceUnsupportedFormatError);
    invalid = NAN;
    CHECK(set(deviceID, kAudioDevicePropertyNominalSampleRate, &invalid, sizeof(invalid)) ==
          kAudioDeviceUnsupportedFormatError);
    format.mChannelsPerFrame = 1;
    CHECK(set(inputID, kAudioStreamPropertyVirtualFormat, &format, sizeof(format)) ==
          kAudioDeviceUnsupportedFormatError);
    CHECK(getRate() == 48000 && requests == initialRequests + 4);

    deferChange = true;
    const Float64 nearSupported = 44100.75;
    OK(set(deviceID, kAudioDevicePropertyNominalSampleRate, &nearSupported, sizeof(nearSupported)));
    CHECK(lastAction == 44100 && getRate() == 48000);
    OK(api->AbortDeviceConfigurationChange(driver, deviceID, lastAction, NULL));
    CHECK(getRate() == 48000 && deviceChanges == initialDevice + 4);
    deferChange = false;
    setRate(48000);
    CHECK(requests == initialRequests + 5);
    OK(api->StopIO(driver, deviceID, 1));
}

extern char **environ;

static void testExports(CFPlugInRef plugin)
{
    CFURLRef url = CFBundleCopyExecutableURL(CFPlugInGetBundle(plugin));
    CHECK(url != NULL);
    char path[4096];
    CHECK(CFURLGetFileSystemRepresentation(url, true, (UInt8 *)path, sizeof(path)));
    CFRelease(url);

    int output[2];
    CHECK(pipe(output) == 0);
    posix_spawn_file_actions_t actions;
    CHECK(posix_spawn_file_actions_init(&actions) == 0);
    CHECK(posix_spawn_file_actions_addclose(&actions, output[0]) == 0);
    CHECK(posix_spawn_file_actions_adddup2(&actions, output[1], STDOUT_FILENO) == 0);
    CHECK(posix_spawn_file_actions_addclose(&actions, output[1]) == 0);
    char *args[] = {"/usr/bin/nm", "-gU", path, NULL};
    pid_t child;
    CHECK(posix_spawn(&child, args[0], &actions, NULL, args, environ) == 0);
    CHECK(posix_spawn_file_actions_destroy(&actions) == 0 && close(output[1]) == 0);
    char symbols[1024];
    size_t length = 0;
    for (;;) {
        CHECK(length < sizeof(symbols) - 1);
        ssize_t count = read(output[0], symbols + length, sizeof(symbols) - length - 1);
        if (count < 0 && errno == EINTR)
            continue;
        CHECK(count >= 0);
        if (count == 0)
            break;
        length += (size_t)count;
    }
    int status;
    CHECK(close(output[0]) == 0 && waitpid(child, &status, 0) == child);
    CHECK(WIFEXITED(status) && WEXITSTATUS(status) == 0);
    symbols[length] = '\0';
    char *firstSpace = strchr(symbols, ' ');
    CHECK(firstSpace != NULL && strcmp(firstSpace, " T _SkylanceVirtualMicCreate\n") == 0);
    printf("     nm -gU: %s", symbols);
}

static unsigned passed;

static void pass(const char *name)
{
    printf("PASS %02u %s\n", ++passed, name);
    fflush(stdout);
}

int main(int argc, char **argv)
{
    CHECK(argc == 2);
    alarm(20);
    CFPlugInRef plugin = testFactory(argv[1]);
    pass("CFPlugIn factory binding, QueryInterface and reference counts");
    testPlugIn();
    pass("Plug-in properties and UID translation");
    testDevice();
    pass("Device properties and default-device scopes");
    testStreams();
    pass("Stream properties, formats and active state");
    testBoundaries();
    pass("Property sizes, truncation, nulls and error codes");
    testClients();
    pass("Client lifecycle and IO reference counts");
    testClock();
    pass("Clock period, monotonicity and seed changes");
    testOrder(true);
    pass("WriteMix before ReadInput, bit-exact");
    testOrder(false);
    pass("ReadInput before WriteMix, one-cycle delay");
    testSilence();
    pass("Immediate silence after writes stop");
    testWrapAndLongWrite();
    pass("Ring wrap, 20,000-frame writes and concurrent reading");
    testCache();
    pass("Repeated sample-time reads do not consume frames");
    testInactive();
    pass("Inactive input and output streams produce silence");
    testRateChanges();
    pass("Sample-rate changes, host reentry, abort and invalid rates");
    testExports(plugin);
    pass("Single exported bundle symbol");
    CHECK(api->Release(driver) == 0);
    CFRelease(plugin);
    alarm(0);
    printf("%u/15 passed\n", passed);
    return passed == 15 ? EXIT_SUCCESS : EXIT_FAILURE;
}
