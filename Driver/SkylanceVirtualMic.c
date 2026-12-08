// Copyright (c) 2026 Skylance. All rights reserved.
#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>

#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

enum {
    kDevice = 2,
    kInputStream = 3,
    kOutputStream = 4,
    kChannels = 2,
    kRingFrames = 16384,
    kRingMask = kRingFrames - 1,
    kMaxLagFrames = 4096,
    kAttachThresholdFrames = 2048,
    kCacheFrames = 4096,
    kClockPeriodFrames = 4096,
    kRateCount = 4,
    kDefaultRate = 48000,
};

#define DEVICE_UID CFSTR("cc.skylance.audio.virtual-mic.device")

_Static_assert(sizeof(uint64_t) == kChannels * sizeof(Float32), "Packed stereo frame size");
_Static_assert(sizeof(uint64_t) == sizeof(Float64), "Clock tick representation");
_Static_assert(ATOMIC_INT_LOCK_FREE == 2 && ATOMIC_LONG_LOCK_FREE == 2 &&
               ATOMIC_LLONG_LOCK_FREE == 2, "Realtime atomics must be lock-free");

static const AudioValueRange gRates[kRateCount] = {
    {16000, 16000}, {44100, 44100}, {48000, 48000}, {96000, 96000},
};
static const UInt32 gFormatFlags =
    kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;

static AudioServerPlugInDriverInterface gInterface;
static AudioServerPlugInDriverInterface *gInterfacePointer = &gInterface;
static AudioServerPlugInDriverRef const gDriver = &gInterfacePointer;
static atomic_uint gReferences;

static pthread_mutex_t gControl = PTHREAD_MUTEX_INITIALIZER;
static AudioServerPlugInHostRef gHost;
static double gTicksPerSecond;
static atomic_uint gRate = kDefaultRate;
static atomic_uint gIOClients;

// Bit 0 is the active state. Incrementing on each input toggle also invalidates cached reads.
static _Atomic(uint64_t) gInputState = 1;
static atomic_bool gOutputActive = true;

typedef struct {
    _Atomic(uint64_t) anchor;
    _Atomic(uint64_t) ticksPerFrameBits;
} ClockSlot;

static ClockSlot gClockSlots[2];
static _Atomic(uint64_t) gClockSeed;

static _Atomic(uint64_t) gRing[kRingFrames];
static _Atomic(uint64_t) gWriteFrame;
static _Atomic(uint64_t) gReadFrame;
static _Atomic(uint64_t) gOverwriteFloor;

// The HAL serializes each direction's operations and quiesces IO before clearing the device.
static bool gHasReadSinceStart;
static struct {
    Float64 sampleTime;
    uint64_t inputState;
    UInt32 frames;
    Float32 audio[kCacheFrames * kChannels];
} gReadCache;

static ULONG retainDriver(void *driver)
{
    if (driver != gDriver)
        return 0;
    unsigned refs = atomic_load_explicit(&gReferences, memory_order_relaxed);
    while (refs != UINT32_MAX) {
        if (atomic_compare_exchange_weak_explicit(&gReferences, &refs, refs + 1,
                                                  memory_order_relaxed, memory_order_relaxed))
            return refs + 1;
    }
    return refs;
}

static ULONG releaseDriver(void *driver)
{
    if (driver != gDriver)
        return 0;
    unsigned refs = atomic_load_explicit(&gReferences, memory_order_relaxed);
    while (refs != 0) {
        if (atomic_compare_exchange_weak_explicit(&gReferences, &refs, refs - 1,
                                                  memory_order_relaxed, memory_order_relaxed))
            return refs - 1;
    }
    return refs;
}

static HRESULT queryInterface(void *driver, REFIID uuid, LPVOID *out)
{
    if (out == NULL)
        return E_POINTER;
    *out = NULL;
    if (driver != gDriver)
        return E_NOINTERFACE;
    CFUUIDRef requested = CFUUIDCreateFromUUIDBytes(kCFAllocatorDefault, uuid);
    if (requested == NULL)
        return E_NOINTERFACE;
    const bool supported = CFEqual(requested, IUnknownUUID) ||
                           CFEqual(requested, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(requested);
    if (!supported)
        return E_NOINTERFACE;
    retainDriver(driver);
    *out = gDriver;
    return S_OK;
}

__attribute__((visibility("default")))
void *SkylanceVirtualMicCreate(CFAllocatorRef allocator, CFUUIDRef requested)
{
    (void)allocator;
    if (requested == NULL || !CFEqual(requested, kAudioServerPlugInTypeUUID))
        return NULL;
    retainDriver(gDriver);
    return gDriver;
}

static void resetClock(UInt32 rate)
{
    const uint64_t seed = atomic_load(&gClockSeed) + 1;
    ClockSlot *slot = &gClockSlots[seed & 1];
    const double ticksPerFrame = gTicksPerSecond / rate;
    uint64_t bits;
    memcpy(&bits, &ticksPerFrame, sizeof(bits));
    atomic_store(&slot->anchor, mach_absolute_time());
    atomic_store(&slot->ticksPerFrameBits, bits);
    atomic_store(&gClockSeed, seed);
}

static void resetLoopback(bool clearAudio)
{
    if (clearAudio) {
        for (size_t i = 0; i < kRingFrames; ++i)
            atomic_store_explicit(&gRing[i], 0, memory_order_relaxed);
    }
    atomic_store_explicit(&gWriteFrame, 0, memory_order_relaxed);
    atomic_store_explicit(&gReadFrame, 0, memory_order_relaxed);
    atomic_store_explicit(&gOverwriteFloor, 0, memory_order_relaxed);
    gHasReadSinceStart = false;
    gReadCache.frames = 0;
}

static OSStatus initialize(AudioServerPlugInDriverRef driver, AudioServerPlugInHostRef host)
{
    if (driver != gDriver)
        return kAudioHardwareBadObjectError;
    if (host == NULL)
        return kAudioHardwareIllegalOperationError;
    mach_timebase_info_data_t timebase;
    if (mach_timebase_info(&timebase) != KERN_SUCCESS || timebase.numer == 0 || timebase.denom == 0)
        return kAudioHardwareUnspecifiedError;

    pthread_mutex_lock(&gControl);
    gHost = host;
    gTicksPerSecond = 1e9 * (double)timebase.denom / (double)timebase.numer;
    resetLoopback(true);
    resetClock(atomic_load_explicit(&gRate, memory_order_relaxed));
    pthread_mutex_unlock(&gControl);
    return noErr;
}

static OSStatus createDevice(AudioServerPlugInDriverRef driver, CFDictionaryRef description,
                             const AudioServerPlugInClientInfo *client, AudioObjectID *outDevice)
{
    (void)description;
    (void)client;
    (void)outDevice;
    return driver == gDriver ? kAudioHardwareUnsupportedOperationError : kAudioHardwareBadObjectError;
}

static bool validDevice(AudioServerPlugInDriverRef driver, AudioObjectID device)
{
    return driver == gDriver && device == kDevice;
}

static OSStatus destroyDevice(AudioServerPlugInDriverRef driver, AudioObjectID device)
{
    return validDevice(driver, device) ? kAudioHardwareUnsupportedOperationError : kAudioHardwareBadObjectError;
}

static OSStatus deviceClient(AudioServerPlugInDriverRef driver, AudioObjectID device,
                             const AudioServerPlugInClientInfo *client)
{
    (void)client;
    return validDevice(driver, device) ? noErr : kAudioHardwareBadObjectError;
}

static UInt32 supportedRate(Float64 requested)
{
    for (unsigned i = 0; i < kRateCount; ++i) {
        if (fabs(requested - gRates[i].mMinimum) <= 1.0)
            return (UInt32)gRates[i].mMinimum;
    }
    return 0;
}

static const AudioObjectPropertyAddress gRateAddress = {
    kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain,
};
static const AudioObjectPropertyAddress gFormatAddresses[] = {
    {kAudioStreamPropertyVirtualFormat, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain},
    {kAudioStreamPropertyPhysicalFormat, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain},
};

static OSStatus performChange(AudioServerPlugInDriverRef driver, AudioObjectID device,
                              UInt64 action, void *info)
{
    (void)info;
    if (!validDevice(driver, device))
        return kAudioHardwareBadObjectError;
    const UInt32 rate = supportedRate((Float64)action);
    if (rate == 0 || rate != action)
        return kAudioDeviceUnsupportedFormatError;

    pthread_mutex_lock(&gControl);
    if (atomic_load_explicit(&gRate, memory_order_relaxed) == rate) {
        pthread_mutex_unlock(&gControl);
        return noErr;
    }
    resetLoopback(true);
    resetClock(rate);
    atomic_store_explicit(&gRate, rate, memory_order_release);
    AudioServerPlugInHostRef host = gHost;
    pthread_mutex_unlock(&gControl);

    if (host != NULL && host->PropertiesChanged != NULL) {
        host->PropertiesChanged(host, kDevice, 1, &gRateAddress);
        host->PropertiesChanged(host, kInputStream, 2, gFormatAddresses);
        host->PropertiesChanged(host, kOutputStream, 2, gFormatAddresses);
    }
    return noErr;
}

static OSStatus abortChange(AudioServerPlugInDriverRef driver, AudioObjectID device,
                            UInt64 action, void *info)
{
    (void)action;
    (void)info;
    return validDevice(driver, device) ? noErr : kAudioHardwareBadObjectError;
}

static OSStatus requestRate(Float64 requested)
{
    const UInt32 rate = supportedRate(requested);
    if (rate == 0)
        return kAudioDeviceUnsupportedFormatError;
    pthread_mutex_lock(&gControl);
    const bool unchanged = atomic_load_explicit(&gRate, memory_order_relaxed) == rate;
    AudioServerPlugInHostRef host = gHost;
    pthread_mutex_unlock(&gControl);

    if (unchanged)
        return noErr;
    if (host == NULL || host->RequestDeviceConfigurationChange == NULL)
        return kAudioHardwareIllegalOperationError;
    return host->RequestDeviceConfigurationChange(host, kDevice, rate, NULL);
}

static void setStreamActive(AudioObjectID stream, bool active, const AudioObjectPropertyAddress *address)
{
    pthread_mutex_lock(&gControl);
    bool changed;
    if (stream == kInputStream) {
        const uint64_t state = atomic_load_explicit(&gInputState, memory_order_relaxed);
        changed = (bool)(state & 1) != active;
        if (changed)
            atomic_store_explicit(&gInputState, state + 1, memory_order_release);
    } else {
        changed = atomic_exchange_explicit(&gOutputActive, active, memory_order_acq_rel) != active;
    }
    AudioServerPlugInHostRef host = gHost;
    pthread_mutex_unlock(&gControl);

    if (changed && host != NULL && host->PropertiesChanged != NULL)
        host->PropertiesChanged(host, stream, 1, address);
}

static AudioStreamBasicDescription streamFormat(Float64 rate)
{
    return (AudioStreamBasicDescription){
        .mSampleRate = rate,
        .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = gFormatFlags,
        .mBytesPerPacket = kChannels * sizeof(Float32),
        .mFramesPerPacket = 1,
        .mBytesPerFrame = kChannels * sizeof(Float32),
        .mChannelsPerFrame = kChannels,
        .mBitsPerChannel = 32,
    };
}

typedef struct {
    AudioChannelLayoutTag tag;
    AudioChannelBitmap bitmap;
    UInt32 count;
    AudioChannelDescription channels[kChannels];
} StereoLayout;

_Static_assert(offsetof(StereoLayout, channels) == offsetof(AudioChannelLayout, mChannelDescriptions),
               "CoreAudio channel layout field offsets");

typedef struct {
    union {
        UInt32 number;
        CFStringRef string;
        UInt32 ids[2];
        Float64 rate;
        AudioValueRange rates[kRateCount];
        StereoLayout layout;
        AudioStreamBasicDescription format;
        AudioStreamRangedDescription formats[kRateCount];
    } value;
    UInt32 size;
    UInt32 elementSize;
    bool writable;
    bool isString;
} Property;

static void numberProperty(Property *property, UInt32 value)
{
    property->value.number = value;
    property->size = sizeof(value);
}

static void stringProperty(Property *property, CFStringRef value)
{
    property->value.string = value;
    property->size = sizeof(value);
    property->isString = true;
}

static void arrayProperty(Property *property, UInt32 count, UInt32 elementSize)
{
    property->size = count * elementSize;
    property->elementSize = elementSize;
}

static bool pluginProperty(AudioObjectPropertySelector selector, Property *p)
{
    switch (selector) {
    case kAudioObjectPropertyManufacturer:
        stringProperty(p, CFSTR("Skylance"));
        return true;
    case kAudioObjectPropertyOwnedObjects:
    case kAudioPlugInPropertyDeviceList:
        p->value.ids[0] = kDevice;
        arrayProperty(p, 1, sizeof(AudioObjectID));
        return true;
    case kAudioPlugInPropertyTranslateUIDToDevice:
        numberProperty(p, kAudioObjectUnknown);
        return true;
    case kAudioPlugInPropertyResourceBundle:
        stringProperty(p, CFSTR(""));
        return true;
    case kAudioObjectPropertyCustomPropertyInfoList:
        arrayProperty(p, 0, sizeof(AudioServerPlugInCustomPropertyInfo));
        return true;
    default:
        return false;
    }
}

static bool deviceProperty(AudioObjectPropertySelector selector, AudioObjectPropertyScope scope,
                           Property *p)
{
    const bool global = scope == kAudioObjectPropertyScopeGlobal;
    const bool input = scope == kAudioObjectPropertyScopeInput;
    switch (selector) {
    case kAudioDevicePropertyDeviceCanBeDefaultDevice:
    case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
        numberProperty(p, input);
        return true;
    case kAudioDevicePropertyLatency:
        numberProperty(p, 0);
        return true;
    case kAudioDevicePropertySafetyOffset:
        numberProperty(p, 64);
        return true;
    case kAudioDevicePropertyStreams:
    case kAudioObjectPropertyOwnedObjects:
        p->value.ids[0] = global || input ? kInputStream : kOutputStream;
        p->value.ids[1] = kOutputStream;
        arrayProperty(p, global ? 2 : 1, sizeof(AudioObjectID));
        return true;
    case kAudioObjectPropertyControlList:
        arrayProperty(p, 0, sizeof(AudioObjectID));
        return true;
    case kAudioDevicePropertyPreferredChannelsForStereo:
        if (global)
            return false;
        p->value.ids[0] = 1;
        p->value.ids[1] = 2;
        arrayProperty(p, 2, sizeof(UInt32));
        return true;
    case kAudioDevicePropertyPreferredChannelLayout:
        p->value.layout = (StereoLayout){
            .tag = kAudioChannelLayoutTag_UseChannelDescriptions,
            .count = kChannels,
            .channels = {{.mChannelLabel = kAudioChannelLabel_Left},
                         {.mChannelLabel = kAudioChannelLabel_Right}},
        };
        p->size = offsetof(AudioChannelLayout, mChannelDescriptions) +
                  kChannels * sizeof(AudioChannelDescription);
        return true;
    default:
        break;
    }

    if (!global)
        return false;
    switch (selector) {
    case kAudioObjectPropertyName:
        stringProperty(p, CFSTR("Skylance Remote Mic"));
        return true;
    case kAudioObjectPropertyManufacturer:
        stringProperty(p, CFSTR("Skylance"));
        return true;
    case kAudioDevicePropertyDeviceUID:
        stringProperty(p, DEVICE_UID);
        return true;
    case kAudioDevicePropertyModelUID:
        stringProperty(p, CFSTR("cc.skylance.audio.virtual-mic.model"));
        return true;
    case kAudioDevicePropertyTransportType:
        numberProperty(p, kAudioDeviceTransportTypeVirtual);
        return true;
    case kAudioDevicePropertyRelatedDevices:
        p->value.ids[0] = kDevice;
        arrayProperty(p, 1, sizeof(AudioObjectID));
        return true;
    case kAudioDevicePropertyClockDomain:
    case kAudioDevicePropertyIsHidden:
        numberProperty(p, 0);
        return true;
    case kAudioDevicePropertyDeviceIsAlive:
    case kAudioDevicePropertyClockIsStable:
        numberProperty(p, 1);
        return true;
    case kAudioDevicePropertyDeviceIsRunning:
        numberProperty(p, atomic_load_explicit(&gIOClients, memory_order_acquire) != 0);
        return true;
    case kAudioDevicePropertyNominalSampleRate:
        p->value.rate = atomic_load_explicit(&gRate, memory_order_acquire);
        p->size = sizeof(p->value.rate);
        p->writable = true;
        return true;
    case kAudioDevicePropertyAvailableNominalSampleRates:
        memcpy(p->value.rates, gRates, sizeof(gRates));
        arrayProperty(p, kRateCount, sizeof(AudioValueRange));
        return true;
    case kAudioDevicePropertyZeroTimeStampPeriod:
        numberProperty(p, kClockPeriodFrames);
        return true;
    case kAudioDevicePropertyClockAlgorithm:
        numberProperty(p, kAudioDeviceClockAlgorithmSimpleIIR);
        return true;
    case kAudioObjectPropertyCustomPropertyInfoList:
        arrayProperty(p, 0, sizeof(AudioServerPlugInCustomPropertyInfo));
        return true;
    default:
        return false;
    }
}

static bool streamProperty(AudioObjectPropertySelector selector, bool input, Property *p)
{
    switch (selector) {
    case kAudioObjectPropertyName:
        stringProperty(p, input ? CFSTR("Skylance Remote Mic Input") : CFSTR("Skylance Remote Mic Output"));
        return true;
    case kAudioStreamPropertyIsActive:
        numberProperty(p, input ? atomic_load_explicit(&gInputState, memory_order_acquire) & 1
                                : atomic_load_explicit(&gOutputActive, memory_order_acquire));
        p->writable = true;
        return true;
    case kAudioStreamPropertyDirection:
        numberProperty(p, input);
        return true;
    case kAudioStreamPropertyTerminalType:
        numberProperty(p, input ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeLine);
        return true;
    case kAudioStreamPropertyStartingChannel:
        numberProperty(p, 1);
        return true;
    case kAudioStreamPropertyLatency:
        numberProperty(p, 0);
        return true;
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat:
        p->value.format = streamFormat(atomic_load_explicit(&gRate, memory_order_acquire));
        p->size = sizeof(p->value.format);
        p->writable = true;
        return true;
    case kAudioStreamPropertyAvailableVirtualFormats:
    case kAudioStreamPropertyAvailablePhysicalFormats:
        for (unsigned i = 0; i < kRateCount; ++i) {
            p->value.formats[i].mFormat = streamFormat(gRates[i].mMinimum);
            p->value.formats[i].mSampleRateRange = gRates[i];
        }
        arrayProperty(p, kRateCount, sizeof(AudioStreamRangedDescription));
        return true;
    default:
        return false;
    }
}

static OSStatus lookup(AudioServerPlugInDriverRef driver, AudioObjectID id,
                       const AudioObjectPropertyAddress *address, Property *p)
{
    if (driver != gDriver || id < kAudioObjectPlugInObject || id > kOutputStream)
        return kAudioHardwareBadObjectError;
    if (address == NULL)
        return kAudioHardwareIllegalOperationError;

    const AudioObjectPropertyScope scope = address->mScope;
    const AudioObjectPropertySelector selector = address->mSelector;
    const bool global = scope == kAudioObjectPropertyScopeGlobal;
    if (address->mElement != kAudioObjectPropertyElementMain ||
        (!global && (id != kDevice ||
                     (scope != kAudioObjectPropertyScopeInput && scope != kAudioObjectPropertyScopeOutput))))
        return kAudioHardwareUnknownPropertyError;

    if (global) {
        switch (selector) {
        case kAudioObjectPropertyBaseClass:
            numberProperty(p, kAudioObjectClassID);
            return noErr;
        case kAudioObjectPropertyClass:
            numberProperty(p, id == kAudioObjectPlugInObject ? kAudioPlugInClassID :
                              id == kDevice ? kAudioDeviceClassID : kAudioStreamClassID);
            return noErr;
        case kAudioObjectPropertyOwner:
            numberProperty(p, id == kAudioObjectPlugInObject ? kAudioObjectUnknown :
                              id == kDevice ? kAudioObjectPlugInObject : kDevice);
            return noErr;
        default:
            break;
        }
    }

    bool found;
    if (id == kAudioObjectPlugInObject)
        found = pluginProperty(selector, p);
    else if (id == kDevice)
        found = deviceProperty(selector, scope, p);
    else
        found = streamProperty(selector, id == kInputStream, p);
    return found ? noErr : kAudioHardwareUnknownPropertyError;
}

static Boolean hasProperty(AudioServerPlugInDriverRef driver, AudioObjectID id, pid_t pid,
                           const AudioObjectPropertyAddress *address)
{
    (void)pid;
    Property property = {0};
    return lookup(driver, id, address, &property) == noErr;
}

static OSStatus isSettable(AudioServerPlugInDriverRef driver, AudioObjectID id, pid_t pid,
                           const AudioObjectPropertyAddress *address, Boolean *out)
{
    (void)pid;
    Property property = {0};
    const OSStatus status = lookup(driver, id, address, &property);
    if (status != noErr)
        return status;
    if (out == NULL)
        return kAudioHardwareIllegalOperationError;
    *out = property.writable;
    return noErr;
}

static OSStatus propertySize(AudioServerPlugInDriverRef driver, AudioObjectID id, pid_t pid,
                             const AudioObjectPropertyAddress *address, UInt32 qualifierSize,
                             const void *qualifier, UInt32 *outSize)
{
    (void)pid;
    (void)qualifierSize;
    (void)qualifier;
    Property property = {0};
    const OSStatus status = lookup(driver, id, address, &property);
    if (status != noErr)
        return status;
    if (outSize == NULL)
        return kAudioHardwareIllegalOperationError;
    *outSize = property.size;
    return noErr;
}

static OSStatus getProperty(AudioServerPlugInDriverRef driver, AudioObjectID id, pid_t pid,
                            const AudioObjectPropertyAddress *address, UInt32 qualifierSize,
                            const void *qualifier, UInt32 size, UInt32 *outSize, void *out)
{
    (void)pid;
    Property property = {0};
    const OSStatus status = lookup(driver, id, address, &property);
    if (status != noErr)
        return status;
    if (out == NULL || outSize == NULL)
        return kAudioHardwareIllegalOperationError;
    *outSize = 0;
    if (size < property.size) {
        if (property.elementSize == 0)
            return kAudioHardwareBadPropertySizeError;
        property.size = size - size % property.elementSize;
    }
    if (id == kAudioObjectPlugInObject && address->mSelector == kAudioPlugInPropertyTranslateUIDToDevice) {
        if (qualifierSize != sizeof(CFStringRef))
            return kAudioHardwareBadPropertySizeError;
        if (qualifier == NULL)
            return kAudioHardwareIllegalOperationError;
        CFStringRef uid;
        memcpy(&uid, qualifier, sizeof(uid));
        if (uid != NULL && CFGetTypeID(uid) == CFStringGetTypeID() && CFEqual(uid, DEVICE_UID))
            property.value.number = kDevice;
    }
    if (property.isString)
        CFRetain(property.value.string);
    if (property.size != 0)
        memcpy(out, &property.value, property.size);
    *outSize = property.size;
    return noErr;
}

static OSStatus setProperty(AudioServerPlugInDriverRef driver, AudioObjectID id, pid_t pid,
                            const AudioObjectPropertyAddress *address, UInt32 qualifierSize,
                            const void *qualifier, UInt32 size, const void *data)
{
    (void)pid;
    (void)qualifierSize;
    (void)qualifier;
    Property property = {0};
    const OSStatus status = lookup(driver, id, address, &property);
    if (status != noErr)
        return status;
    if (!property.writable || data == NULL)
        return kAudioHardwareIllegalOperationError;
    if (size != property.size)
        return kAudioHardwareBadPropertySizeError;

    switch (address->mSelector) {
    case kAudioDevicePropertyNominalSampleRate: {
        Float64 rate;
        memcpy(&rate, data, sizeof(rate));
        return requestRate(rate);
    }
    case kAudioStreamPropertyIsActive: {
        UInt32 active;
        memcpy(&active, data, sizeof(active));
        if (active > 1)
            return kAudioHardwareIllegalOperationError;
        setStreamActive(id, active != 0, address);
        return noErr;
    }
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat: {
        AudioStreamBasicDescription format;
        memcpy(&format, data, sizeof(format));
        const AudioStreamBasicDescription expected = streamFormat(format.mSampleRate);
        if (format.mFormatID != expected.mFormatID || format.mFormatFlags != expected.mFormatFlags ||
            format.mBytesPerPacket != expected.mBytesPerPacket ||
            format.mFramesPerPacket != expected.mFramesPerPacket ||
            format.mBytesPerFrame != expected.mBytesPerFrame ||
            format.mChannelsPerFrame != expected.mChannelsPerFrame ||
            format.mBitsPerChannel != expected.mBitsPerChannel)
            return kAudioDeviceUnsupportedFormatError;
        return requestRate(format.mSampleRate);
    }
    default:
        return kAudioHardwareIllegalOperationError;
    }
}

static OSStatus startIO(AudioServerPlugInDriverRef driver, AudioObjectID device, UInt32 client)
{
    (void)client;
    if (!validDevice(driver, device))
        return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&gControl);
    const unsigned clients = atomic_load_explicit(&gIOClients, memory_order_relaxed);
    if (clients == UINT32_MAX) {
        pthread_mutex_unlock(&gControl);
        return kAudioHardwareIllegalOperationError;
    }
    if (clients == 0) {
        resetLoopback(true);
        resetClock(atomic_load_explicit(&gRate, memory_order_relaxed));
    }
    atomic_store_explicit(&gIOClients, clients + 1, memory_order_release);
    pthread_mutex_unlock(&gControl);
    return noErr;
}

static OSStatus stopIO(AudioServerPlugInDriverRef driver, AudioObjectID device, UInt32 client)
{
    (void)client;
    if (!validDevice(driver, device))
        return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&gControl);
    const unsigned clients = atomic_load_explicit(&gIOClients, memory_order_relaxed);
    if (clients == 1)
        resetLoopback(false);
    if (clients != 0)
        atomic_store_explicit(&gIOClients, clients - 1, memory_order_release);
    pthread_mutex_unlock(&gControl);
    return noErr;
}

static OSStatus zeroTimeStamp(AudioServerPlugInDriverRef driver, AudioObjectID device, UInt32 client,
                              Float64 *sample, UInt64 *hostTime, UInt64 *seed)
{
    (void)client;
    if (!validDevice(driver, device))
        return kAudioHardwareBadObjectError;
    if (sample == NULL || hostTime == NULL || seed == NULL)
        return kAudioHardwareIllegalOperationError;

    uint64_t generation, anchor, bits;
    // A stalled publisher leaves the previously published slot readable.
    do {
        generation = atomic_load(&gClockSeed);
        const ClockSlot *slot = &gClockSlots[generation & 1];
        anchor = atomic_load(&slot->anchor);
        bits = atomic_load(&slot->ticksPerFrameBits);
    } while (generation != atomic_load(&gClockSeed));

    double ticksPerFrame;
    memcpy(&ticksPerFrame, &bits, sizeof(ticksPerFrame));
    const uint64_t now = mach_absolute_time();
    const double ticksPerPeriod = ticksPerFrame * kClockPeriodFrames;
    const uint64_t periods = now >= anchor && ticksPerPeriod > 0
        ? (uint64_t)((double)(now - anchor) / ticksPerPeriod) : 0;
    *sample = (Float64)(periods * kClockPeriodFrames);
    *hostTime = anchor + (uint64_t)((double)periods * ticksPerPeriod);
    *seed = generation;
    return noErr;
}

static OSStatus willDoIO(AudioServerPlugInDriverRef driver, AudioObjectID device, UInt32 client,
                         UInt32 operation, Boolean *willDo, Boolean *inPlace)
{
    (void)client;
    if (!validDevice(driver, device))
        return kAudioHardwareBadObjectError;
    if (willDo == NULL || inPlace == NULL)
        return kAudioHardwareIllegalOperationError;
    *willDo = operation == kAudioServerPlugInIOOperationWriteMix ||
              operation == kAudioServerPlugInIOOperationReadInput;
    *inPlace = true;
    return noErr;
}

static OSStatus ioBoundary(AudioServerPlugInDriverRef driver, AudioObjectID device, UInt32 client,
                           UInt32 operation, UInt32 frames, const AudioServerPlugInIOCycleInfo *cycle)
{
    (void)driver;
    (void)device;
    (void)client;
    (void)operation;
    (void)frames;
    (void)cycle;
    return noErr;
}

static void writeMix(UInt32 frames, const void *buffer)
{
    const uint64_t end = atomic_load_explicit(&gWriteFrame, memory_order_relaxed) + frames;
    const UInt32 kept = frames < kRingFrames ? frames : kRingFrames;
    const unsigned char *audio = buffer;
    audio += (size_t)(frames - kept) * sizeof(uint64_t);
    const bool active = atomic_load_explicit(&gOutputActive, memory_order_acquire);

    // Publish the overwrite boundary before touching slots the reader could still be copying.
    const uint64_t floor = end > kRingFrames ? end - kRingFrames : 0;
    atomic_store_explicit(&gOverwriteFloor, floor, memory_order_release);
    const uint64_t start = end - kept;
    for (UInt32 i = 0; i < kept; ++i) {
        uint64_t stereo = 0;
        if (active)
            memcpy(&stereo, audio + (size_t)i * sizeof(stereo), sizeof(stereo));
        atomic_store_explicit(&gRing[(start + i) & kRingMask], stereo, memory_order_release);
    }
    atomic_store_explicit(&gWriteFrame, end, memory_order_release);
}

static void readInput(UInt32 frames, const AudioServerPlugInIOCycleInfo *cycle, void *buffer)
{
    const size_t bytes = (size_t)frames * sizeof(uint64_t);
    const uint64_t inputState = atomic_load_explicit(&gInputState, memory_order_acquire);
    if ((inputState & 1) == 0) {
        memset(buffer, 0, bytes);
        return;
    }
    const Float64 sample = cycle != NULL ? cycle->mInputTime.mSampleTime : 0;
    if (cycle != NULL && frames == gReadCache.frames && inputState == gReadCache.inputState &&
        sample == gReadCache.sampleTime) {
        memcpy(buffer, gReadCache.audio, bytes);
        return;
    }

    const uint64_t write = atomic_load_explicit(&gWriteFrame, memory_order_acquire);
    uint64_t read = atomic_load_explicit(&gReadFrame, memory_order_relaxed);
    const uint64_t lag = write > read ? write - read : 0;
    const uint64_t lagLimit = frames > kMaxLagFrames ? frames : kMaxLagFrames;
    if (lag > lagLimit) {
        read = write - (frames < kMaxLagFrames ? frames : kMaxLagFrames);
    } else if (!gHasReadSinceStart &&
               lag > (frames > kAttachThresholdFrames ? frames : kAttachThresholdFrames)) {
        read = write - frames;
    }
    const uint64_t available = write > read ? write - read : 0;
    const UInt32 take = available < frames ? (UInt32)available : frames;
    unsigned char *audio = buffer;
    UInt32 valid = take;
    if (take != 0) {
        for (UInt32 i = 0; i < take; ++i) {
            const uint64_t stereo = atomic_load_explicit(&gRing[(read + i) & kRingMask], memory_order_acquire);
            memcpy(audio + (size_t)i * sizeof(stereo), &stereo, sizeof(stereo));
        }
        // If a slot came from a concurrent overwrite, its acquire load also observes the floor.
        const uint64_t latest = atomic_load_explicit(&gWriteFrame, memory_order_acquire);
        const uint64_t floor = atomic_load_explicit(&gOverwriteFloor, memory_order_acquire);
        if (latest < read || latest - read > kRingFrames || read < floor)
            valid = 0;
    }
    if (valid < frames)
        memset(audio + (size_t)valid * sizeof(uint64_t), 0, (size_t)(frames - valid) * sizeof(uint64_t));

    atomic_store_explicit(&gReadFrame, read + take, memory_order_release);
    gHasReadSinceStart = true;
    gReadCache.frames = 0;
    if (cycle != NULL && frames <= kCacheFrames) {
        memcpy(gReadCache.audio, buffer, bytes);
        gReadCache.sampleTime = sample;
        gReadCache.inputState = inputState;
        gReadCache.frames = frames;
    }
}

static OSStatus doIO(AudioServerPlugInDriverRef driver, AudioObjectID device, AudioObjectID stream,
                     UInt32 client, UInt32 operation, UInt32 frames, const AudioServerPlugInIOCycleInfo *cycle,
                     void *mainBuffer, void *secondaryBuffer)
{
    (void)client;
    (void)secondaryBuffer;
    if (!validDevice(driver, device) || (stream != kInputStream && stream != kOutputStream))
        return kAudioHardwareBadObjectError;
    if (frames == 0 || mainBuffer == NULL)
        return noErr;
    if (operation == kAudioServerPlugInIOOperationWriteMix && stream == kOutputStream)
        writeMix(frames, mainBuffer);
    else if (operation == kAudioServerPlugInIOOperationReadInput && stream == kInputStream)
        readInput(frames, cycle, mainBuffer);
    else
        return kAudioHardwareUnsupportedOperationError;
    return noErr;
}

static AudioServerPlugInDriverInterface gInterface = {
    ._reserved = NULL,
    .QueryInterface = queryInterface,
    .AddRef = retainDriver,
    .Release = releaseDriver,
    .Initialize = initialize,
    .CreateDevice = createDevice,
    .DestroyDevice = destroyDevice,
    .AddDeviceClient = deviceClient,
    .RemoveDeviceClient = deviceClient,
    .PerformDeviceConfigurationChange = performChange,
    .AbortDeviceConfigurationChange = abortChange,
    .HasProperty = hasProperty,
    .IsPropertySettable = isSettable,
    .GetPropertyDataSize = propertySize,
    .GetPropertyData = getProperty,
    .SetPropertyData = setProperty,
    .StartIO = startIO,
    .StopIO = stopIO,
    .GetZeroTimeStamp = zeroTimeStamp,
    .WillDoIOOperation = willDoIO,
    .BeginIOOperation = ioBoundary,
    .DoIOOperation = doIO,
    .EndIOOperation = ioBoundary,
};
