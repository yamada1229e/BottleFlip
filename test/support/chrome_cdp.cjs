const pause = ms => new Promise(resolve => setTimeout(resolve, ms));

async function waitUntil(action, description, timeout = 25000) {
  const limit = Date.now() + timeout;
  let lastError;
  while (Date.now() < limit) {
    try {
      const result = await action();
      if (result) return result;
    } catch (error) {
      lastError = error;
    }
    await pause(200);
  }
  throw Error(description + (lastError ? ": " + lastError.message : ""));
}

function connect(socket) {
  let sequence = 0;
  const pending = new Map();
  const outbound = [];
  socket.addEventListener("message", ({data}) => {
    const reply = JSON.parse(data);
    if (reply.method === "Network.requestWillBeSent") {
      outbound.push(reply.params.request.url);
    }
    if (pending.has(reply.id)) pending.get(reply.id)(reply);
  });
  function send(method, params = {}) {
    return new Promise((resolve, reject) => {
      const id = ++sequence;
      const timer = setTimeout(() => {
        pending.delete(id);
        reject(Error(method + " timed out"));
      }, 30000);
      pending.set(id, reply => {
        clearTimeout(timer);
        pending.delete(id);
        if (reply.error) reject(Error(reply.error.message));
        else resolve(reply.result);
      });
      socket.send(JSON.stringify({id, method, params}));
    });
  }
  const evaluate = async expression => {
    const reply = await send("Runtime.evaluate", {expression, awaitPromise: true, returnByValue: true});
    if (reply.exceptionDetails) throw Error(reply.result.description || reply.exceptionDetails.text);
    return reply.result.value;
  };
  return {send, evaluate, outbound};
}

async function clickLabel(devtools, label, {exact = false} = {}) {
  const find = async () => {
    const tree = await devtools.send("Accessibility.getFullAXTree");
    const matching = tree.nodes.filter(node => !node.ignored && node.backendDOMNodeId &&
      (exact ? node.name?.value === label : String(node.name?.value || "").includes(label)));
    return matching.find(node => ["button", "link"].includes(node.role?.value)) ||
      matching.find(node => node.role?.value !== "StaticText");
  };
  const node = await waitUntil(find, "Missing accessible control " + label, 12000);
  const remote = await devtools.send("DOM.resolveNode", {backendNodeId:node.backendDOMNodeId});
  await devtools.send("Runtime.callFunctionOn", {
    objectId: remote.object.objectId,
    functionDeclaration: "function () { this.click(); }",
  });
}
module.exports = {pause, connect, waitUntil, clickLabel};
