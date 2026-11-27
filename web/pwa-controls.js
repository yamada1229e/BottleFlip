(() => {
  "use strict";
  let installPrompt, updateReady = false, installed = false;
  const signal = () => window.dispatchEvent(new Event("bottleflip-pwa-change"));
  const standalone = matchMedia("(display-mode: standalone)");
  standalone.addEventListener?.("change", signal);
  window.addEventListener("beforeinstallprompt", event => {
    event.preventDefault();
    installPrompt = event;
    signal();
  });
  window.addEventListener("appinstalled", () => {
    installed = true;
    installPrompt = undefined;
    signal();
  });
  navigator.serviceWorker?.addEventListener("controllerchange", signal);
  window.bottleFlipPwaState = () => ({
    supported: Boolean(window.isSecureContext && navigator.serviceWorker),
    installed: installed || standalone.matches || navigator.standalone === true,
    installable: Boolean(installPrompt),
    offlineReady: Boolean(navigator.serviceWorker?.controller),
    updateReady,
  });
  window.bottleFlipInstall = async () => {
    if (!installPrompt) return false;
    const current = installPrompt;
    installPrompt = undefined;
    try {
      await current.prompt();
      return (await current.userChoice).outcome === "accepted";
    } catch {
      return false;
    } finally {
      signal();
    }
  };
  window.bottleFlipUpdateReady = () => {
    if (!updateReady) {
      updateReady = true;
      signal();
    }
  };
  window.bottleFlipBadge = count => {
    try {
      const pending = count > 0 ? navigator.setAppBadge?.(count) : navigator.clearAppBadge?.();
      pending?.catch(() => {});
    } catch {
      // The browser decides whether a shortcut can show a badge.
    }
  };

  let audio, enabled = false, nextSound = 0;
  window.bottleFlipEnableSound = value => {
    enabled = value;
    if (!enabled && audio?.state === "running") audio.suspend().catch(() => {});
  };
  window.addEventListener("pointerdown", () => {
    if (!enabled || !window.AudioContext) return;
    audio ??= new AudioContext();
    if (audio.state === "suspended") audio.resume().catch(() => {});
  }, {capture: true});
  window.bottleFlipPlaySound = kind => {
    if (!enabled || audio?.state !== "running" || audio.currentTime < nextSound) return;
    const start = audio.currentTime;
    nextSound = start + 1.25;
    const notes = kind === "victory" ? [523.25, 659.25, 783.99] : [587.33, 739.99];
    for (const [index, frequency] of notes.entries()) {
      const at = start + index * 0.075;
      const tone = audio.createOscillator();
      const gain = audio.createGain();
      tone.type = "sine";
      tone.frequency.value = frequency;
      gain.gain.setValueAtTime(0.001, at);
      gain.gain.exponentialRampToValueAtTime(0.075, at + 0.018);
      gain.gain.exponentialRampToValueAtTime(0.001, at + 0.15);
      tone.connect(gain).connect(audio.destination);
      tone.onended = () => { tone.disconnect(); gain.disconnect(); };
      tone.start(at);
      tone.stop(at + 0.16);
    }
  };

  window.addEventListener("flutter-first-frame", () => {
    document.querySelector("#bottleflip-splash")?.remove();
  }, {once: true});
})();
