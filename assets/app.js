    /* ============================================================
       1. MOBILE-OPTIMIZED ZERO-LAG 247-FRAME SCROLL ENGINE
       ============================================================ */
    (() => {
      const canvas = document.getElementById('canvas');
      const stageBlur = document.getElementById('stageBlur');
      const heroWhoami = document.getElementById('heroWhoami');
      const ctx = canvas.getContext('2d', { alpha: false, desynchronized: true }) || canvas.getContext('2d', { alpha: false });
      const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
      const isPageMode = new URLSearchParams(window.location.search).has('page');

      const isMobile = () => window.innerWidth <= 760;
      const DEFAULT_FRAME_NUMS = [1, 5, 6, 7, 8, 14, 15, 16, 17, 18, 19, 20, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97, 98, 99, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127, 128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 143, 144, 145, 146, 147, 148, 149, 150, 151, 152, 153, 154, 155, 156, 157, 158, 159, 160, 161, 162, 163, 164, 165, 166, 167, 168, 169, 170, 171, 172, 173, 174, 175, 176, 177, 178, 179, 180, 181, 182, 183, 184, 185, 186, 187, 188, 189, 190, 191, 192, 193, 194, 195, 196, 197, 198, 199, 200, 201, 202, 203, 204, 205, 206, 207, 208, 209, 210, 211, 212, 213, 214, 215, 216, 217, 218, 219, 220, 221, 222, 223, 224, 225, 226, 227, 228, 229, 230, 231, 232, 233, 234, 235, 236, 237, 238, 239, 240, 241, 242, 243, 244, 245, 246, 247, 248, 249, 250, 251, 252, 253, 254, 255, 256, 257, 258];
      const MOBILE_FRAME_NUMS = Array.from({ length: 198 }, (_, i) => i + 1);
      const DAMPING = 11.5;

      const deviceMem = navigator.deviceMemory || 4;
      let currentMode = null;
      let loadGeneration = 0;

      const getFetchConcurrency = () => isMobile() ? 4 : 8;
      const getDecodeConcurrency = () => isMobile() ? 2 : 3;
      const getKeyframeStride = () => isMobile() ? 24 : 16;
      const getLookaheadRadius = () => isMobile() ? 14 : 26;
      const getMaxBitmaps = () => isMobile() ? 28 : (deviceMem <= 4 ? 48 : 84);

      let frameUrls = [];
      let totalFrames = 0;
      let blobs = [];
      let fetching = [];
      let bitmaps = [];
      let decoding = [];
      let bitmapUseOrder = new Map();
      let pinnedKeyframes = new Set();
      let useTick = 0;

      let activeDecodes = 0;
      let targetFrame = 0;
      let currentFrame = 0;
      let drawnFrame = -1;
      let drawnWidth = 0;
      let drawnHeight = 0;
      let lastDirection = 1;
      let lastTime = 0;
      let rafId = 0;

      let viewW = 0, viewH = 0, canvasW = 0, canvasH = 0, decodeW = 0, decodeH = 0;
      const supportsBitmap = typeof createImageBitmap === 'function';

      const FRAME_VER = '1797954617462523-247';
      const MOBILE_FRAME_VER = '1797956272271750-198';

      function defaultUrls(mobile) {
        if (mobile) {
          return MOBILE_FRAME_NUMS.map((n) => `./1797956272271750-jpg-frames/ezgif-frame-${String(n).padStart(3, '0')}.jpg?v=${MOBILE_FRAME_VER}`);
        }
        return DEFAULT_FRAME_NUMS.map((n) => `./1797954617462523-jpg-frames/ezgif-frame-${String(n).padStart(3, '0')}.jpg?v=${FRAME_VER}`);
      }

      function computeDecodeSize(cw, ch) {
        const mobile = isMobile();
        const maxW = mobile ? 720 : 1920;
        const maxH = mobile ? 1280 : 1080;
        const aspect = mobile ? (9 / 16) : (16 / 9);
        let w, h;
        if (cw / Math.max(1, ch) >= aspect) {
          w = Math.min(maxW, cw);
          h = Math.round(w / aspect);
        } else {
          h = Math.min(maxH, ch);
          w = Math.round(h * aspect);
        }
        return { w: Math.max(180, Math.round(w / 16) * 16), h: Math.max(180, Math.round(h / 16) * 16) };
      }

      function clearBitmaps() {
        for (let i = 0; i < bitmaps.length; i++) {
          if (bitmaps[i]) {
            if (typeof bitmaps[i].close === 'function') bitmaps[i].close();
            bitmaps[i] = null;
          }
        }
        bitmapUseOrder.clear();
      }

      function resizeCanvas() {
        const dpr = Math.min(window.devicePixelRatio || 1, isMobile() ? 1.4 : 2);
        const w = window.innerWidth;
        const h = window.innerHeight;
        const nextCW = Math.max(1, Math.round(w * dpr));
        const nextCH = Math.max(1, Math.round(h * dpr));
        if (nextCW === canvasW && nextCH === canvasH && w === viewW && h === viewH) return;

        viewW = w; viewH = h; canvasW = nextCW; canvasH = nextCH;
        canvas.width = canvasW; canvas.height = canvasH;

        const nextDecode = computeDecodeSize(canvasW, canvasH);
        if (decodeW === 0 || Math.abs(nextDecode.w - decodeW) > 160 || Math.abs(nextDecode.h - decodeH) > 90) {
          decodeW = nextDecode.w; decodeH = nextDecode.h;
          clearBitmaps();
        }
        ctx.imageSmoothingEnabled = true;
        ctx.imageSmoothingQuality = isMobile() ? 'medium' : 'high';
        drawnWidth = 0; drawnHeight = 0;

        const nextMode = isMobile() ? 'mobile' : 'desktop';
        if (currentMode !== null && nextMode !== currentMode) {
          loadFrameSet(nextMode === 'mobile');
          return;
        }

        updateTargetFromScroll();
        updateStageEffects();
        renderFrame(Math.round(currentFrame), true);
        scheduleDecodes();
      }

      function getScrollProgress() {
        const maxScroll = Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
        const y = Math.max(0, Math.min(maxScroll, window.scrollY || window.pageYOffset || 0));
        return y / maxScroll;
      }

      function updateTargetFromScroll() {
        if (totalFrames <= 1) { targetFrame = 0; return; }
        const nextTarget = getScrollProgress() * (totalFrames - 1);
        if (nextTarget !== targetFrame) {
          lastDirection = nextTarget > targetFrame ? 1 : -1;
          targetFrame = nextTarget;
        }
      }

      function updateStageEffects() {
        if (isPageMode) return;
        const y = window.scrollY || 0;
        const vh = Math.max(1, window.innerHeight);

        if (heroWhoami) {
          const heroP = Math.max(0, Math.min(1, y / (vh * 0.68)));
          const heroOpacity = 1 - heroP;
          heroWhoami.style.opacity = heroOpacity.toFixed(3);
          heroWhoami.style.transform = `translate3d(0, ${(-heroP * 20).toFixed(1)}px, 0)`;
          heroWhoami.style.visibility = heroOpacity > 0.01 ? 'visible' : 'hidden';
        }

        const blurStart = vh * 0.36;
        const blurFull = vh * 0.96;
        const blurP = Math.max(0, Math.min(1, (y - blurStart) / Math.max(1, blurFull - blurStart)));
        stageBlur.style.opacity = (blurP * 0.95).toFixed(3);
      }

      function drawImageFitted(img) {
        const iw = img.width || img.naturalWidth || 1920;
        const ih = img.height || img.naturalHeight || 1080;
        const cw = canvasW, ch = canvasH;
        const viewportAspect = cw / Math.max(1, ch);
        const imageAspect = iw / Math.max(1, ih);

        // Keep face framed on tall mobile screens using cover with center-top focus
        let dw, dh;
        if (viewportAspect < imageAspect) { dh = ch; dw = dh * imageAspect; }
        else { dw = cw; dh = dw / imageAspect; }
        const dx = (cw - dw) * 0.5;
        const dy = (ch - dh) * 0.42;
        ctx.drawImage(img, dx, dy, dw, dh);
      }

      function findBestAvailableFrame(desiredIndex) {
        if (bitmaps[desiredIndex]) return desiredIndex;
        for (let dist = 1; dist < totalFrames; dist++) {
          const prev = desiredIndex - dist, next = desiredIndex + dist;
          if (prev >= 0 && bitmaps[prev]) return prev;
          if (next < totalFrames && bitmaps[next]) return next;
        }
        return -1;
      }

      function renderFrame(desiredIndex, force = false) {
        if (totalFrames === 0) return;
        const bestIndex = findBestAvailableFrame(Math.max(0, Math.min(totalFrames - 1, desiredIndex)));
        if (bestIndex === -1) return;
        if (!force && bestIndex === drawnFrame && canvasW === drawnWidth && canvasH === drawnHeight) return;
        drawImageFitted(bitmaps[bestIndex]);
        drawnFrame = bestIndex; drawnWidth = canvasW; drawnHeight = canvasH;
        bitmapUseOrder.set(bestIndex, ++useTick);
      }

      function evictIfNeeded(centerIndex) {
        const maxBitmaps = getMaxBitmaps();
        if (bitmapUseOrder.size <= maxBitmaps) return;
        const candidates = [];
        for (const [idx] of bitmapUseOrder) {
          if (idx === drawnFrame || (pinnedKeyframes.has(idx) && Math.abs(idx - centerIndex) > 0)) continue;
          const dist = Math.abs(idx - centerIndex);
          if (dist <= 4) continue;
          candidates.push({ idx, dist, tick: bitmapUseOrder.get(idx) || 0 });
        }
        candidates.sort((a, b) => (b.dist - a.dist) || (a.tick - b.tick));
        let i = 0;
        while (bitmapUseOrder.size > maxBitmaps && i < candidates.length) {
          const victim = candidates[i++].idx;
          if (bitmaps[victim] && typeof bitmaps[victim].close === 'function') bitmaps[victim].close();
          bitmaps[victim] = null;
          bitmapUseOrder.delete(victim);
        }
      }

      function pickNextDecodeIndex() {
        const lookahead = getLookaheadRadius();
        const center = Math.round(targetFrame);
        const current = Math.round(currentFrame);
        if (blobs[center] && !bitmaps[center] && !decoding[center]) return center;
        if (blobs[current] && !bitmaps[current] && !decoding[current]) return current;
        for (let step = 1; step <= lookahead; step++) {
          const ahead = center + step * lastDirection;
          if (ahead >= 0 && ahead < totalFrames && blobs[ahead] && !bitmaps[ahead] && !decoding[ahead]) return ahead;
          const behind = center - step * lastDirection;
          if (behind >= 0 && behind < totalFrames && blobs[behind] && !bitmaps[behind] && !decoding[behind]) return behind;
        }
        for (const kf of pinnedKeyframes) if (blobs[kf] && !bitmaps[kf] && !decoding[kf]) return kf;
        return -1;
      }

      async function decodeFrame(index, gen) {
        const blob = blobs[index];
        if (!blob || bitmaps[index] || decoding[index]) return;
        decoding[index] = true; activeDecodes++;
        try {
          const bmp = await createImageBitmap(blob);
          if (gen !== loadGeneration) {
            if (bmp && typeof bmp.close === 'function') bmp.close();
            return;
          }
          bitmaps[index] = bmp;
          bitmapUseOrder.set(index, ++useTick);
          evictIfNeeded(Math.round(currentFrame));
          const desired = Math.round(currentFrame);
          if (drawnFrame === -1 || Math.abs(index - desired) < Math.abs(drawnFrame - desired)) renderFrame(desired, true);
        } catch { }
        finally {
          if (gen === loadGeneration) {
            decoding[index] = false;
            activeDecodes = Math.max(0, activeDecodes - 1);
            scheduleDecodes();
          }
        }
      }

      function scheduleDecodes() {
        const maxDecodes = getDecodeConcurrency();
        while (activeDecodes < maxDecodes) {
          const next = pickNextDecodeIndex();
          if (next === -1) break;
          decodeFrame(next, loadGeneration);
        }
      }

      function buildFetchQueue() {
        const stride = getKeyframeStride();
        const queue = [], added = new Set();
        const add = (i) => { if (i >= 0 && i < totalFrames && !added.has(i)) { added.add(i); queue.push(i); } };
        add(0); add(totalFrames - 1);
        for (let i = 0; i < totalFrames; i += stride) add(i);
        for (let i = Math.floor(stride / 2); i < totalFrames; i += stride) add(i);
        for (let i = 0; i < totalFrames; i += 4) add(i);
        for (let i = 0; i < totalFrames; i++) add(i);
        return queue;
      }

      async function fetchFrame(index, gen) {
        if (gen !== loadGeneration || blobs[index] || fetching[index]) return;
        fetching[index] = true;
        try {
          const res = await fetch(frameUrls[index], { cache: 'default' });
          if (!res.ok || gen !== loadGeneration) return;
          const blob = await res.blob();
          if (gen !== loadGeneration) return;
          blobs[index] = blob;
          const dist = Math.abs(index - Math.round(targetFrame));
          if (index === 0 || drawnFrame === -1 || dist <= getLookaheadRadius() || pinnedKeyframes.has(index)) scheduleDecodes();
        } catch { }
        finally { if (gen === loadGeneration) fetching[index] = false; }
      }

      function startPreloading(gen) {
        const queue = buildFetchQueue();
        const concurrency = getFetchConcurrency();
        let cursor = 0;
        async function worker() {
          while (gen === loadGeneration && cursor < queue.length) await fetchFrame(queue[cursor++], gen);
        }
        fetchFrame(0, gen).finally(() => {
          if (gen !== loadGeneration) return;
          cursor = 1;
          for (let i = 0; i < concurrency; i++) worker();
        });
      }

      function tick(now) {
        const dt = lastTime ? Math.min(0.05, (now - lastTime) * 0.001) : 1 / 60;
        lastTime = now;
        const diff = targetFrame - currentFrame;
        if (reducedMotion.matches || Math.abs(diff) < 0.02) currentFrame = targetFrame;
        else currentFrame += diff * (1 - Math.exp(-DAMPING * dt));
        renderFrame(Math.round(currentFrame));
        scheduleDecodes();
        if (Math.abs(targetFrame - currentFrame) >= 0.02) rafId = requestAnimationFrame(tick);
        else { rafId = 0; lastTime = 0; }
      }

      function kickLoop() { if (!rafId) rafId = requestAnimationFrame(tick); }
      function onScroll() { updateTargetFromScroll(); updateStageEffects(); kickLoop(); }

      async function loadFrameSet(mobile) {
        const gen = ++loadGeneration;
        currentMode = mobile ? 'mobile' : 'desktop';
        const apiEndpoint = mobile ? '/api/frames-mobile' : '/api/frames';
        const urlPrefix = mobile ? '/frames-mobile/' : '/frames/';
        const ver = mobile ? MOBILE_FRAME_VER : FRAME_VER;
        let nextUrls = [];

        try {
          const res = await fetch(apiEndpoint, { cache: 'no-store' });
          if (res.ok) {
            const names = await res.json();
            if (Array.isArray(names) && names.length > 0) nextUrls = names.map((n) => `${urlPrefix}${encodeURIComponent(n)}?v=${ver}`);
          }
        } catch { }
        if (gen !== loadGeneration) return;
        if (nextUrls.length === 0) nextUrls = defaultUrls(mobile);

        clearBitmaps();
        frameUrls = nextUrls;
        totalFrames = frameUrls.length;
        blobs = new Array(totalFrames).fill(null);
        fetching = new Array(totalFrames).fill(false);
        bitmaps = new Array(totalFrames).fill(null);
        decoding = new Array(totalFrames).fill(false);
        activeDecodes = 0;
        drawnFrame = -1;
        drawnWidth = 0;
        drawnHeight = 0;
        useTick = 0;
        pinnedKeyframes.clear();
        const stride = getKeyframeStride();
        pinnedKeyframes.add(0); pinnedKeyframes.add(totalFrames - 1);
        for (let i = 0; i < totalFrames; i += stride) pinnedKeyframes.add(i);

        updateTargetFromScroll();
        currentFrame = targetFrame;
        updateStageEffects();
        startPreloading(gen);
        kickLoop();
      }

      async function init() {
        resizeCanvas();
        window.addEventListener('scroll', onScroll, { passive: true });
        window.addEventListener('resize', resizeCanvas, { passive: true });
        await loadFrameSet(isMobile());
      }

      init();
    })();

    /* ============================================================
       2. LOAD 10 SECTION HTML FILES, THEN INIT NAV & REVEALS
       ============================================================ */
    async function initPortfolioUI() {
      const header = document.getElementById('siteHeader');
      const menuBtn = document.getElementById('menuBtn');
      const navLinks = Array.from(document.querySelectorAll('.nav-links a'));
      const hashLinks = navLinks.filter((a) => (a.getAttribute('href') || '').startsWith('#'));
      const sectionIds = hashLinks.map((a) => a.getAttribute('href').slice(1));

      const setActive = (id) => {
        hashLinks.forEach((a) => {
          const match = a.getAttribute('href') === `#${id}`;
          a.classList.toggle('active', match);
          if (match) a.setAttribute('aria-current', 'page');
          else a.removeAttribute('aria-current');
        });
      };

      // Support standalone page view when opened via ?page=<section-id>
      const pageParam = new URLSearchParams(window.location.search).get('page');
      if (pageParam) {
        const targetSec = document.getElementById(pageParam);
        if (targetSec) {
          document.body.classList.add('page-mode');
          targetSec.classList.add('is-page-target');
          targetSec.querySelectorAll('.reveal').forEach((el) => el.classList.add('in-view'));
          setActive(pageParam);
          hashLinks.forEach((a) => {
            const id = a.getAttribute('href').slice(1);
            a.setAttribute('href', id === 'home' ? './' : `./?page=${id}`);
          });
        }
      }

      const updateHeader = () => header.classList.toggle('scrolled', (window.scrollY || 0) > 24);
      updateHeader();
      window.addEventListener('scroll', updateHeader, { passive: true });

      menuBtn.addEventListener('click', () => {
        const open = header.classList.toggle('menu-open');
        menuBtn.setAttribute('aria-expanded', String(open));
      });

      navLinks.forEach((link) => {
        link.addEventListener('click', () => {
          header.classList.remove('menu-open');
          menuBtn.setAttribute('aria-expanded', 'false');
          const href = link.getAttribute('href') || '';
          if (href.startsWith('#') && !pageParam) setActive(href.slice(1));
        });
      });

      const revealEls = document.querySelectorAll('.reveal');
      if ('IntersectionObserver' in window) {
        const revealIO = new IntersectionObserver((entries) => {
          entries.forEach((entry) => {
            if (entry.isIntersecting) {
              entry.target.classList.add('in-view');
              revealIO.unobserve(entry.target);
            }
          });
        }, { threshold: 0.08 });
        revealEls.forEach((el) => revealIO.observe(el));

        if (!pageParam) {
          const navIO = new IntersectionObserver((entries) => {
            entries.forEach((entry) => {
              if (entry.isIntersecting) setActive(entry.target.id);
            });
          }, { rootMargin: '-36% 0px -54% 0px' });
          sectionIds.forEach((id) => {
            const sec = document.getElementById(id);
            if (sec) navIO.observe(sec);
          });
        }
      } else {
        revealEls.forEach((el) => el.classList.add('in-view'));
      }
    }

    async function loadSections() {
      const slots = Array.from(document.querySelectorAll('.section-slot[data-section]'));
      await Promise.all(slots.map(async (slot) => {
        const url = slot.getAttribute('data-section');
        try {
          const res = await fetch(url, { cache: 'default' });
          if (!res.ok) return;
          const html = await res.text();
          const tpl = document.createElement('template');
          tpl.innerHTML = html.trim();
          slot.replaceWith(tpl.content);
        } catch {}
      }));
      initPortfolioUI();
      window.dispatchEvent(new Event('resize'));
      window.dispatchEvent(new Event('scroll'));
      if (window.location.hash) {
        const target = document.getElementById(window.location.hash.slice(1));
        if (target) target.scrollIntoView({ behavior: 'auto' });
      }
    }

    loadSections();
