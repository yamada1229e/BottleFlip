(() => {
  const splash = document.getElementById("bottleflip-splash");
  const retry = document.getElementById("startup-retry");
  const japanese = (navigator.language || "ja").startsWith("ja");
  retry.textContent = japanese ? "再試行" : "Try again";
  retry.addEventListener("click", () => location.reload());
  window.bottleFlipStartupProblem = () => {
    if (!splash.isConnected) return;
    splash.querySelector("progress").hidden = true;
    document.getElementById("startup-status").textContent = japanese
      ? "起動に時間がかかっています。初回はオンラインで開いてください。"
      : "Startup is taking longer than expected. An internet connection is needed on the first visit.";
    retry.hidden = false;
  };
  document.getElementById("flutter-bootstrap").addEventListener("error", window.bottleFlipStartupProblem);
  const timer = setTimeout(window.bottleFlipStartupProblem, 20000);
  window.addEventListener("flutter-first-frame", () => {
    clearTimeout(timer);
    splash.remove();
  }, {once: true});
})();
