/* Copyright (c) 2026 Skylance LLC. MIT License. */
(function () {
  "use strict";

  const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  // 1. Subtle ambient acoustic starfield canvas (MagicSpeak aesthetic)
  function initField(canvas) {
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    let w = 0, h = 0, dots = [], raf = 0;

    function resize() {
      const rect = canvas.getBoundingClientRect();
      w = Math.max(1, rect.width);
      h = Math.max(1, rect.height);
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      const count = Math.min(72, Math.max(28, Math.round((w * h) / 14500)));
      dots = Array.from({ length: count }, (_, i) => ({
        x: ((i * 193.7) % w),
        y: ((i * 97.3) % h),
        r: 0.8 + (i % 4) * 0.42,
        vx: ((i % 7) - 3) * 0.055,
        vy: -0.04 - (i % 5) * 0.03,
        hue: i % 3 === 0 ? "91,231,255" : (i % 3 === 1 ? "91,224,194" : "139,123,255"),
        phase: i * 0.8
      }));
    }

    function draw(t) {
      ctx.clearRect(0, 0, w, h);
      for (const p of dots) {
        if (!reduced) {
          p.x = (p.x + p.vx + w) % w;
          p.y = (p.y + p.vy + h) % h;
        }
        const alpha = 0.18 + 0.24 * (0.5 + 0.5 * Math.sin(t * 0.0014 + p.phase));
        ctx.fillStyle = `rgba(${p.hue},${alpha.toFixed(3)})`;
        ctx.beginPath();
        ctx.arc(p.x, p.y, p.r, 0, Math.PI * 2);
        ctx.fill();
      }
      if (!reduced) raf = requestAnimationFrame(draw);
    }

    resize();
    draw(0);
    window.addEventListener("resize", resize, { passive: true });
    document.addEventListener("visibilitychange", () => {
      if (document.hidden && raf) {
        cancelAnimationFrame(raf);
        raf = 0;
      } else if (!document.hidden && !reduced && !raf) {
        raf = requestAnimationFrame(draw);
      }
    });
  }
  initField(document.getElementById("hero-field"));

  // 2. Mobile nav drawer
  const menuBtn = document.querySelector(".menu-btn");
  const navPanel = document.getElementById("nav-panel");
  if (menuBtn && navPanel) {
    menuBtn.addEventListener("click", () => {
      const open = menuBtn.getAttribute("aria-expanded") === "true";
      menuBtn.setAttribute("aria-expanded", String(!open));
      navPanel.hidden = open;
    });
    navPanel.querySelectorAll("a").forEach((a) => {
      a.addEventListener("click", () => {
        menuBtn.setAttribute("aria-expanded", "false");
        navPanel.hidden = true;
      });
    });
  }

  // 3. Showcase tabs
  const tabs = document.querySelectorAll(".tab-btn");
  const panels = document.querySelectorAll(".showcase-panel");
  tabs.forEach((btn) => {
    btn.addEventListener("click", () => {
      const target = btn.getAttribute("data-tab");
      tabs.forEach((b) => b.setAttribute("aria-selected", String(b === btn)));
      panels.forEach((p) => p.classList.toggle("is-active", p.getAttribute("data-panel") === target));
    });
  });

  // 4. Light/Dark screenshot toggles inside showcase
  document.querySelectorAll("[data-toggle-group]").forEach((group) => {
    const imgId = group.getAttribute("data-target-img");
    const img = imgId ? document.getElementById(imgId) : null;
    if (!img) return;
    const buttons = group.querySelectorAll("button[data-src]");
    buttons.forEach((b) => {
      b.addEventListener("click", () => {
        buttons.forEach((x) => x.setAttribute("aria-pressed", String(x === b)));
        img.src = b.getAttribute("data-src");
      });
    });
  });

  // 5. Hydrate live release metadata from /release.json
  fetch("/release.json", { cache: "no-cache" })
    .then((r) => (r.ok ? r.json() : null))
    .then((meta) => {
      if (!meta) return;
      document.querySelectorAll("[data-dl-primary]").forEach((a) => {
        if (meta.cdnUrl) a.setAttribute("href", meta.cdnUrl);
        if (meta.fileName) a.setAttribute("download", meta.fileName);
      });
      document.querySelectorAll("[data-dl-github]").forEach((a) => {
        if (meta.githubUrl) a.setAttribute("href", meta.githubUrl);
      });
      document.querySelectorAll("[data-release-version]").forEach((el) => {
        if (meta.version) el.textContent = "v" + meta.version;
      });
      document.querySelectorAll("[data-release-size]").forEach((el) => {
        if (meta.sizeLabel) el.textContent = meta.sizeLabel;
      });
      document.querySelectorAll("[data-release-sha]").forEach((el) => {
        if (meta.sha256) el.textContent = meta.sha256;
      });
    })
    .catch(() => {});

  // 6. Copy SHA-256 checksum
  document.querySelectorAll("[data-copy-sha]").forEach((btn) => {
    btn.addEventListener("click", () => {
      const code = document.querySelector("[data-release-sha]");
      if (!code) return;
      const text = code.textContent.trim();
      const orig = btn.textContent;
      const copiedLabel = btn.getAttribute("data-copied") || "Copied";
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(() => {
          btn.textContent = copiedLabel;
          setTimeout(() => { btn.textContent = orig; }, 1600);
        }).catch(() => {});
      }
    });
  });
})();
