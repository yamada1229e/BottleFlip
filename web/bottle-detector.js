(() => {
  "use strict";
  let worker, frame, preparing, pending, timer, generation = 0, sequence = 0;
  const unsupported = Symbol("worker-graphics-unavailable");
  const asset = name => new URL(name, document.baseURI);

  function release() {
    generation++;
    preparing = undefined;
    worker?.terminate();
    worker = undefined;
    frame?.remove();
    frame = undefined;
    clearTimeout(timer);
    const operation = pending;
    pending = undefined;
    operation?.reject(Error("Inference stopped"));
  }

  function settle(data) {
    if (!pending || data.id !== pending.id) return;
    clearTimeout(timer);
    const operation = pending;
    pending = undefined;
    if (data.unsupported) operation.reject(unsupported);
    else if (data.failed) operation.reject(Error("Local inference failed"));
    else operation.resolve(data.value);
  }

  function run(op, inputs = {}) {
    if (pending) return Promise.reject(Error("Inference busy"));
    const id = ++sequence;
    return new Promise((resolve, reject) => {
      pending = {id, resolve, reject};
      timer = setTimeout(release, op === "prepare" ? 18000 : 4000);
      if (worker) {
        // Keep the original pixels for same-frame pose analysis. One copy in flight.
        try { worker.postMessage({id, op, ...inputs}); }
        catch { release(); }
      } else {
        const api = frame?.contentWindow?.bottleFlipFrameDetector;
        if (!api) { release(); return; }
        Promise.resolve(op === "prepare" ? api.prepare() : api.detect(
          inputs.pixels, inputs.width, inputs.height)).then(
          value => settle({id, value}), () => settle({id, failed: true}));
      }
    });
  }

  async function start(epoch) {
    await globalThis.bottleFlipCacheVision?.();
    if (generation !== epoch) throw Error("Inference stopped");
    if (typeof Worker === "function" && typeof OffscreenCanvas === "function") {
      worker = new Worker(asset("bottle-inference-worker.js"));
      worker.onmessage = ({data}) => settle(data);
      worker.onerror = event => { event.preventDefault(); release(); };
      try { await run("prepare"); return true; }
      catch (error) {
        if (generation !== epoch || error !== unsupported) throw error;
        worker.terminate();
        worker = undefined;
      }
    }
    // Dispose the entire DOM realm on browsers without worker graphics.
    frame = document.createElement("iframe");
    frame.hidden = true;
    frame.title = "BottleFlip";
    await new Promise((resolve, reject) => {
      const id = ++sequence;
      pending = {id, resolve, reject};
      timer = setTimeout(release, 5000);
      frame.onload = () => settle({id});
      frame.onerror = () => settle({id, failed: true});
      frame.src = asset("bottle-inference-frame.html");
      document.body.append(frame);
    });
    if (generation !== epoch) throw Error("Inference stopped");
    await run("prepare");
    return true;
  }

  function prepare() {
    if (!preparing) {
      const epoch = generation;
      preparing = start(epoch).catch(error => {
        if (epoch === generation) release();
        throw error;
      });
    }
    return preparing;
  }

  globalThis.bottleFlipPrepareDetector = prepare;
  globalThis.bottleFlipReleaseDetector = release;
  globalThis.bottleFlipDetectBottles = async (pixels, width, height) => {
    if (!ArrayBuffer.isView(pixels) || !Number.isInteger(width) || !Number.isInteger(height) ||
        width < 1 || height < 1 || width * height > 320 * 570 ||
        pixels.byteLength !== width * height * 4) return [];
    await prepare();
    return run("detect", {pixels, width, height});
  };
})();
