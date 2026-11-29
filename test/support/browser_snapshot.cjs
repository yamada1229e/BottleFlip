// Read test-owned state. Supports both the legacy raw JSON and segmented schema.
const latestSession = "(async () => {" + String.raw`
  const request = indexedDB.open("bottleflip");
  const get = operation => new Promise((resolve, reject) => {
    operation.onsuccess = () => resolve(operation.result);
    operation.onerror = () => reject(operation.error);
  });
  const db = await get(request);
  try {
    const segments = db.objectStoreNames.contains("snapshotSegments");
    const tx = db.transaction(segments ? ["snapshots", "snapshotSegments"] : ["snapshots"]);
    const value = await get(tx.objectStore("snapshots").get("data"));
    if (typeof value !== "string") return null;
    if (!value.startsWith("bottleflip-segments-v1\n")) return JSON.parse(value).sessions?.at(-1) ?? null;
    const {id, count} = JSON.parse(value.slice(value.indexOf("\n") + 1)).active;
    const chunks = await get(tx.objectStore("snapshotSegments").getAll(IDBKeyRange.bound([id, 0], [id, count - 1])));
    return JSON.parse(await new Blob(chunks).text()).sessions?.at(-1) ?? null;
  } finally {
    db.close();
  }
` + "})()";

module.exports = { latestSession };
