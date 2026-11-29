(() => {
  "use strict";
  let installPrompt, updateReady = false, installed = false;
  let offlineIssue = false, extrasReady = false, preparing = false;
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
  window.bottleFlipOfflineCommand = (worker, command) => new Promise((resolve, reject) => {
    const channel = new MessageChannel();
    const finish = (callback, result) => {
      clearTimeout(timer);
      channel.port1.close();
      callback(result);
    };
    const timer = setTimeout(() => finish(reject, Error("Offline preparation timed out")), 120000);
    channel.port1.onmessage = ({data}) => data?.ok
      ? finish(resolve, data.ready)
      : finish(reject, Error("Offline assets could not be saved"));
    try { worker.postMessage(command, [channel.port2]); }
    catch (error) { finish(reject, error); }
  });
  const refresh = async () => {
    const worker = navigator.serviceWorker?.controller;
    if (worker && new URL(worker.scriptURL).searchParams.has("renderer")) {
      try { extrasReady = await window.bottleFlipOfflineCommand(worker, "offline-state"); }
      catch { extrasReady = false; }
    }
    signal();
  };
  navigator.serviceWorker?.addEventListener("controllerchange", refresh);
  window.addEventListener("flutter-first-frame", refresh, {once: true});
  window.bottleFlipOfflineIssue = value => {
    offlineIssue = value;
    signal();
  };
  window.bottleFlipPrepareOffline = async () => {
    const worker = navigator.serviceWorker?.controller;
    if (!worker || preparing) return;
    preparing = true;
    offlineIssue = false;
    signal();
    try {
      extrasReady = await window.bottleFlipOfflineCommand(worker, "prepare-offline");
    } catch {
      offlineIssue = true;
    } finally {
      preparing = false;
      signal();
    }
  };
  window.bottleFlipPwaState = () => ({
    supported: Boolean(window.isSecureContext && navigator.serviceWorker),
    installed: installed || standalone.matches || navigator.standalone === true,
    installable: Boolean(installPrompt),
    offlineReady: Boolean(navigator.serviceWorker?.controller),
    updateReady, offlineIssue, extrasReady, preparing,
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
  window.bottleFlipUpdateReady = value => {
    if (updateReady !== value) {
      updateReady = value;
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

})();
