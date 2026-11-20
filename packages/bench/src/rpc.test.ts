import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { jsonRpc, readUrl } from "./rpc.js";

const SECRET_URL = "https://rpc.example/v2/secret-token";

describe("rpc", () => {
  it("sends a User-Agent and does not put the endpoint in errors", async () => {
    let userAgent: string | null = null;
    const rpc = jsonRpc(SECRET_URL, "lasna", async (_url, init) => {
      userAgent = new Headers(init?.headers).get("user-agent");
      throw new Error(`connect failed ${SECRET_URL}`);
    });
    await assert.rejects(rpc.request("eth_chainId", []), (error: unknown) => {
      assert.ok(error instanceof Error);
      assert.equal(error.message.includes(SECRET_URL), false);
      assert.match(error.message, /lasna eth_chainId failed: connect failed \[rpc\]/);
      return true;
    });
    assert.equal(userAgent, "tandem");

    const httpRpc = jsonRpc(
      SECRET_URL,
      "base-sepolia",
      async () => new Response("no", { status: 401 }),
    );
    await assert.rejects(httpRpc.request("eth_getBalance", []), (error: unknown) => {
      assert.ok(error instanceof Error);
      assert.equal(error.message, "base-sepolia eth_getBalance failed: HTTP 401");
      assert.equal(error.message.includes(SECRET_URL), false);
      return true;
    });
  });

  it("returns JSON-RPC results and redacts endpoints echoed by the node", async () => {
    const ok = jsonRpc(SECRET_URL, "lasna", async () =>
      Response.json({ jsonrpc: "2.0", id: 1, result: "0x1" }),
    );
    assert.equal(await ok.request("eth_chainId", []), "0x1");

    const failing = jsonRpc(SECRET_URL, "lasna", async () =>
      Response.json({
        jsonrpc: "2.0",
        id: 1,
        error: { code: -32000, message: `boom ${SECRET_URL}` },
      }),
    );
    await assert.rejects(failing.request("eth_call", []), (error: unknown) => {
      assert.ok(error instanceof Error);
      assert.equal(error.message.includes(SECRET_URL), false);
      assert.match(error.message, /boom \[rpc\]/);
      return true;
    });
  });

  it("reads a URL status with GET and does not treat the body as the result", async () => {
    let method = "";
    let redirect = "";
    const result = await readUrl("https://health.fixture.test/tandem", async (_url, init) => {
      method = init?.method ?? "";
      redirect = init?.redirect ?? "";
      return new Response("page", { status: 200 });
    });
    assert.equal(result.status, 200);
    assert.equal(method, "GET");
    assert.equal(redirect, "follow");
  });
});
