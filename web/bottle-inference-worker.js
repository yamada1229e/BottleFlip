(() => {
  "use strict";
  const base = new URL("vision/", self.location.href);
  const expected = "0720bf247bd76e6594ea28fa9c6f7c5242be774818997dbbeffc4da460c723bb";
  let loading;
  async function load() {
    const { FilesetResolver, ObjectDetector } = await import(new URL("vision_bundle.mjs", base));
    if (!(await FilesetResolver.isSimdSupported())) throw Error("Wasm SIMD is unavailable");
    const files = await FilesetResolver.forVisionTasks(new URL("wasm", base).href);
    const response = await fetch(new URL("efficientdet_lite0.tflite", base), {
      credentials: "same-origin", mode: "same-origin", redirect: "error",
    });
    if (!response.ok || !response.body) throw Error("Local model unavailable");
    const reader = response.body.getReader();
    const weights = new Uint8Array(4602795);
    let length = 0;
    try {
      for (;;) {
        const {done, value} = await reader.read();
        if (done) break;
        if (length + value.length > weights.length) throw Error("Model length mismatch");
        weights.set(value, length);
        length += value.length;
      }
    } finally {
      await reader.cancel();
      reader.releaseLock();
    }
    if (length !== weights.length) throw Error("Model length mismatch");
    const digest = await crypto.subtle.digest("SHA-256", weights);
    const hex = Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
    if (hex !== expected) throw Error("Model checksum mismatch");
    return ObjectDetector.createFromOptions(files, {
      baseOptions: {modelAssetBuffer: weights, delegate: "CPU"},
      runningMode: "IMAGE",
      maxResults: 8,
      categoryAllowlist: ["bottle"],
      scoreThreshold: 0.37,
    });
  }
  function detector() {
    loading ??= load().catch(error => {
      loading = undefined;
      throw error;
    });
    return loading;
  }
  async function prepare() {
    await detector();
    return true;
  };
  async function detect(pixels, width, height) {
    if (!Number.isInteger(width) || !Number.isInteger(height) ||
        width < 1 || height < 1 || width * height > 320 * 570 ||
        pixels.byteLength !== width * height * 4) return [];
    const model = await detector();
    const frame = new ImageData(
      new Uint8ClampedArray(pixels.buffer, pixels.byteOffset, pixels.byteLength), width, height,
    );
    return model.detect(frame).detections.flatMap(({boundingBox, categories}) => {
      if (!boundingBox || categories[0]?.categoryName !== "bottle") return [];
      return [{
        x: boundingBox.originX, y: boundingBox.originY,
        width: boundingBox.width, height: boundingBox.height, score: categories[0].score,
      }];
    });
  }
  if (typeof document !== "undefined") {
    // Called directly by the same-origin parent; no window message receiver.
    self.bottleFlipFrameDetector = {prepare, detect};
    return;
  }
  self.onmessage = async ({data}) => {
    const {id, op} = data;
    try {
      if (op === "prepare") {
        // MediaPipe needs a graphics context for input even on its CPU path.
        const safari = /Version\/(\d+).*Safari/.exec(navigator.userAgent);
        const canvas = typeof OffscreenCanvas === "function" && new OffscreenCanvas(1, 1);
        const gl = canvas && canvas.getContext("webgl2");
        if (!gl || (safari && Number(safari[1]) < 17)) {
          self.postMessage({id, unsupported: true});
          return;
        }
        gl.getExtension("WEBGL_lose_context")?.loseContext();
        self.postMessage({id, value: await prepare()});
      } else if (op === "detect") {
        self.postMessage({id, value: await detect(data.pixels, data.width, data.height)});
      }
    } catch { self.postMessage({id, failed: true}); }
  };
})();
