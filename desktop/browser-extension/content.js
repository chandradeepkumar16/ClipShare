(() => {
  if (window.__clipshareMediaBridgeLoaded) return;
  window.__clipshareMediaBridgeLoaded = true;

  const api = typeof browser !== "undefined" ? browser : chrome;
  if (!api || !api.runtime || !api.runtime.onMessage) return;

  let lastSignature = "";
  let playbackTicker = null;
  let lastActiveElement = null;
  let lastInteractionAt = 0;
  let cachedIsBrave = null;

  async function checkIsBrave() {
    if (cachedIsBrave !== null) return cachedIsBrave;
    try {
      if (navigator.brave && typeof navigator.brave.isBrave === "function") {
        cachedIsBrave = Boolean(await navigator.brave.isBrave());
        return cachedIsBrave;
      }
    } catch (_) {}
    cachedIsBrave = false;
    return false;
  }

  function collectMediaElements(root = document, depth = 0) {
    if (!root || depth > 4) return [];
    const results = [];
    try {
      const nodes = root.querySelectorAll("video, audio");
      for (const n of nodes) results.push(n);
      const all = root.querySelectorAll("*");
      for (const el of all) {
        if (el.shadowRoot) {
          results.push(...collectMediaElements(el.shadowRoot, depth + 1));
        }
      }
    } catch (_) {}
    return results;
  }

  function isMeaningfulMedia(el) {
    if (!el) return false;
    if (!el.paused && !el.ended) return true;
    const dur = Number.isFinite(el.duration) ? el.duration : 0;
    if (el.currentTime > 0.25 && (dur === 0 || el.currentTime < dur)) return true;
    if (el === lastActiveElement && Date.now() - lastInteractionAt < 180000) return true;
    if (dur > 2 && el.readyState >= 1) return true;
    return false;
  }

  function scoreElement(el) {
    let score = 0;
    if (!el.paused && !el.ended) score += 10000;
    if (el.tagName === "VIDEO") score += 200;
    try {
      const rect = el.getBoundingClientRect();
      score += Math.min(2000, (rect.width * rect.height) / 500);
    } catch (_) {}
    const dur = Number.isFinite(el.duration) ? el.duration : 0;
    if (dur > 5) score += 150;
    if (el.currentTime > 0) score += 80;
    if (el === lastActiveElement) score += 500;
    return score;
  }

  function pickPrimaryMedia() {
    const candidates = collectMediaElements().filter(isMeaningfulMedia);
    if (!candidates.length) return null;
    candidates.sort((a, b) => scoreElement(b) - scoreElement(a));
    return candidates[0];
  }

  function cleanTitle(raw) {
    let s = (raw || "").trim();
    s = s.replace(/\s*[-–|•]\s*(YouTube|YouTube Music|Netflix|Prime Video|Spotify|Twitch|JioHotstar|Hotstar|Vimeo|SoundCloud)\s*$/i, "");
    return s.trim() || document.title || location.hostname;
  }

  function inferSiteName() {
    const ogSite = document.querySelector('meta[property="og:site_name"]')?.getAttribute("content")?.trim();
    if (ogSite) return ogSite;
    const host = (location.hostname || "").replace(/^www\./, "");
    if (host.includes("youtube.com") || host === "youtu.be") return host.startsWith("music.") ? "YouTube Music" : "YouTube";
    if (host.includes("netflix.com")) return "Netflix";
    if (host.includes("spotify.com")) return "Spotify Web";
    if (host.includes("twitch.tv")) return "Twitch";
    if (host.includes("soundcloud.com")) return "SoundCloud";
    if (host.includes("hotstar.com")) return "JioHotstar";
    if (host.includes("primevideo.com")) return "Prime Video";
    if (host.includes("vimeo.com")) return "Vimeo";
    return host || "Browser";
  }

  function extractArtworkUrl(el) {
    // YouTube's Media Session artwork can be a generic music icon. The video
    // ID identifies the actual thumbnail currently playing.
    try {
      const url = new URL(location.href);
      const vid = url.searchParams.get("v") || (url.hostname === "youtu.be" ? url.pathname.slice(1) : "");
      if ((url.hostname.includes("youtube.com") || url.hostname === "youtu.be") && /^[\w-]{11}$/.test(vid)) {
        return `https://i.ytimg.com/vi/${vid}/hqdefault.jpg`;
      }
    } catch (_) {}
    const msMeta = navigator.mediaSession && navigator.mediaSession.metadata;
    if (msMeta && Array.isArray(msMeta.artwork) && msMeta.artwork.length > 0) {
      const sorted = [...msMeta.artwork].sort((a, b) => {
        const aw = parseInt((a.sizes || "0").split("x")[0], 10) || 0;
        const bw = parseInt((b.sizes || "0").split("x")[0], 10) || 0;
        return bw - aw;
      });
      if (sorted[0] && sorted[0].src) return sorted[0].src;
    }

    if (el && el.poster) {
      try {
        return new URL(el.poster, location.href).href;
      } catch (_) {}
    }

    try {
      const url = new URL(location.href);
      const vid = url.searchParams.get("v");
      if ((url.hostname.includes("youtube.com") || url.hostname === "youtu.be") && vid) {
        return `https://i.ytimg.com/vi/${encodeURIComponent(vid)}/hqdefault.jpg`;
      }
    } catch (_) {}

    const ogImg = document.querySelector('meta[property="og:image"]')?.getAttribute("content")
      || document.querySelector('meta[name="twitter:image"]')?.getAttribute("content");
    if (ogImg) {
      try {
        return new URL(ogImg, location.href).href;
      } catch (_) {}
    }

    return "";
  }

  function hasDomControl(selectors) {
    for (const sel of selectors) {
      try {
        const node = document.querySelector(sel);
        if (node && !node.disabled && node.getAttribute("aria-disabled") !== "true") {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  async function buildState() {
    const el = pickPrimaryMedia();
    const isBrave = await checkIsBrave();
    const ms = navigator.mediaSession;
    const msMeta = ms && ms.metadata;
    if (!el) {
      if (ms && msMeta && msMeta.title) {
        const playing = ms.playbackState === "playing";
        const art = Array.isArray(msMeta.artwork) && msMeta.artwork.length > 0 ? (msMeta.artwork[msMeta.artwork.length - 1].src || "") : "";
        return {
          hasMedia: true,
          playing,
          buffering: false,
          status: playing ? "Playing" : "Paused",
          title: cleanTitle(msMeta.title),
          artist: (msMeta.artist || "").trim() || inferSiteName(),
          siteName: inferSiteName(),
          isBrave,
          artworkUrl: art,
          currentTime: 0,
          duration: 0,
          playbackRate: 1,
          volume: 1.0,
          muted: false,
          canSeek: false,
          canControlVolume: true,
          canNextPrev: true,
          tabUrl: location.href,
          isTopFrame: window.top === window,
          updatedAtMs: Date.now()
        };
      }
      return { hasMedia: false };
    }
    const rawTitle = (msMeta && msMeta.title)
      || document.querySelector("h1.ytd-watch-metadata yt-formatted-string, #title h1 yt-formatted-string")?.textContent
      || document.title;
    const title = cleanTitle(rawTitle);

    const artist = (msMeta && msMeta.artist)
      || document.querySelector("#owner #channel-name a, ytd-channel-name a")?.textContent?.trim()
      || inferSiteName();

    const duration = Number.isFinite(el.duration) && el.duration > 0 ? el.duration : 0;
    const currentTime = Number.isFinite(el.currentTime) ? el.currentTime : 0;
    const ended = Boolean(el.ended);
    const paused = Boolean(el.paused);
    const buffering = !paused && !ended && el.readyState < 3;
    const playing = !paused && !ended;

    let status = "Paused";
    if (ended) status = "Ended";
    else if (buffering) status = "Buffering";
    else if (playing) status = "Playing";

    const canDomNextPrev = hasDomControl([
      ".ytp-next-button",
      ".ytp-prev-button",
      'button[data-testid="control-button-skip-forward"]',
      'button[data-testid="control-button-skip-back"]',
      '[aria-label*="Next" i]',
      '[aria-label*="Previous" i]'
    ]);

    return {
      hasMedia: true,
      playing,
      buffering,
      status,
      title,
      artist: (artist || "").trim() || inferSiteName(),
      siteName: inferSiteName(),
      isBrave,
      artworkUrl: extractArtworkUrl(el),
      currentTime: Math.round(currentTime * 10) / 10,
      duration: Math.round(duration * 10) / 10,
      playbackRate: Number.isFinite(el.playbackRate) && el.playbackRate > 0 ? el.playbackRate : 1,
      volume: typeof el.volume === "number" ? Math.round(el.volume * 100) / 100 : 1.0,
      muted: Boolean(el.muted),
      canSeek: duration > 0,
      canControlVolume: true,
      canNextPrev: canDomNextPrev || duration > 30,
      tabUrl: location.href,
      isTopFrame: window.top === window,
      updatedAtMs: Date.now()
    };
  }

  function syncTicker(playing) {
    if (playing && !playbackTicker) {
      playbackTicker = setInterval(() => {
        pushState(false);
      }, 900);
    } else if (!playing && playbackTicker) {
      clearInterval(playbackTicker);
      playbackTicker = null;
    }
  }

  async function pushState(force) {
    const state = await buildState();
    syncTicker(Boolean(state.playing));

    const sig = state.hasMedia
      ? `${state.status}|${state.title}|${state.artist}|${Math.floor(state.currentTime)}|${Math.floor(state.duration)}|${state.playbackRate}|${Math.round(state.volume * 100)}|${state.muted}|${state.artworkUrl}`
      : "none";

    if (!force && sig === lastSignature) return;
    lastSignature = sig;

    try {
      api.runtime.sendMessage({ type: "CLIPSHARE_MEDIA_STATE", payload: state }, () => void api.runtime.lastError);
    } catch (_) {}
  }

  function triggerDomClick(selectors) {
    for (const sel of selectors) {
      try {
        const node = document.querySelector(sel);
        if (node && !node.disabled && node.getAttribute("aria-disabled") !== "true") {
          node.click();
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  function executeCommand(msg) {
    const el = pickPrimaryMedia();
    if (!el) return { ok: false, reason: "no_media_element" };

    const action = msg.action || "";
    lastActiveElement = el;
    lastInteractionAt = Date.now();

    switch (action) {
      case "playpause":
        if (el.paused || el.ended) {
          Promise.resolve(el.play()).catch(() => {});
        } else {
          el.pause();
        }
        break;
      case "play":
        Promise.resolve(el.play()).catch(() => {});
        break;
      case "pause":
        el.pause();
        break;
      case "seek_-10": {
        const dur = Number.isFinite(el.duration) ? el.duration : Infinity;
        el.currentTime = Math.max(0, Math.min(dur, el.currentTime - 10));
        break;
      }
      case "seek_10": {
        const dur = Number.isFinite(el.duration) ? el.duration : Infinity;
        el.currentTime = Math.max(0, Math.min(dur, el.currentTime + 10));
        break;
      }
      case "seek_to": {
        const target = Number(msg.position);
        const dur = Number.isFinite(el.duration) ? el.duration : Infinity;
        if (Number.isFinite(target)) {
          el.currentTime = Math.max(0, Math.min(dur, target));
        }
        break;
      }
      case "set_media_volume": {
        const vol = Number(msg.value);
        if (Number.isFinite(vol)) {
          const clamped = Math.max(0, Math.min(1, vol));
          el.volume = clamped;
          if (clamped > 0 && el.muted) el.muted = false;
        }
        break;
      }
      case "toggle_mute":
        el.muted = !el.muted;
        break;
      case "mute":
        el.muted = true;
        break;
      case "unmute":
        el.muted = false;
        break;
      case "next": {
        const clicked = triggerDomClick([
          ".ytp-next-button",
          'button[data-testid="control-button-skip-forward"]',
          '[aria-label*="Next" i]',
          'button[title*="Next" i]'
        ]);
        if (!clicked && Number.isFinite(el.duration) && el.duration > 30) {
          el.currentTime = Math.min(el.duration, el.currentTime + 30);
        }
        break;
      }
      case "prev": {
        const clicked = triggerDomClick([
          ".ytp-prev-button",
          'button[data-testid="control-button-skip-back"]',
          '[aria-label*="Previous" i]',
          'button[title*="Previous" i]'
        ]);
        if (!clicked) {
          el.currentTime = 0;
        }
        break;
      }
      default:
        return { ok: false, reason: "unsupported_action" };
    }

    setTimeout(() => pushState(true), 60);
    return { ok: true };
  }

  // Capture-phase listeners catch dynamically created shadow-DOM & portal <video>/<audio> elements reliably
  const captureEvents = ["play", "pause", "playing", "waiting", "ended", "seeked", "volumechange", "loadedmetadata", "durationchange"];
  for (const evt of captureEvents) {
    document.addEventListener(
      evt,
      (e) => {
        const target = e.target;
        if (target && (target.tagName === "VIDEO" || target.tagName === "AUDIO")) {
          lastActiveElement = target;
          lastInteractionAt = Date.now();
          pushState(true);
        }
      },
      true
    );
  }

  // YouTube SPA navigation & metadata update hooks
  document.addEventListener("yt-navigate-finish", () => {
    lastSignature = "";
    setTimeout(() => pushState(true), 300);
  });
  document.addEventListener("yt-page-data-updated", () => {
    setTimeout(() => pushState(true), 250);
  });

  api.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (!msg) return false;
    if (msg.type === "CLIPSHARE_MEDIA_COMMAND") {
      const res = executeCommand(msg);
      sendResponse(res);
      return false;
    }
    if (msg.type === "CLIPSHARE_PING_MEDIA") {
      pushState(true);
      sendResponse({ ok: true });
      return false;
    }
    return false;
  });

  // Keep paused and background-tab sessions alive without replaying media.
  setInterval(() => { if (collectMediaElements().length) pushState(true); }, 5000);
  let lastHref = location.href;
  pushState(true);
  setInterval(() => {
    if (location.href !== lastHref) {
      lastHref = location.href;
      lastSignature = "";
      setTimeout(() => pushState(true), 450);
    } else if (collectMediaElements().length > 0 && lastSignature === "none") {
      pushState(true);
    }
  }, 1800);
})();
