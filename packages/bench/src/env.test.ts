import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { loadRpcUrls, parseEnvFile } from "./env.js";

describe("env", () => {
  it("parses quotes, export, comments, and CRLF without keeping unrelated secrets", () => {
    const parsed = parseEnvFile(
      [
        "export LASNA_RPC_URL=https://rpc.example/lasna # public",
        "BASE_SEPOLIA_RPC_URL='https://rpc.example/base'",
        'UNICHAIN_SEPOLIA_RPC_URL="https://rpc.example/uni#frag"',
        "DEPLOYER_PRIVATE_KEY=0xabc",
        "",
        "# comment",
      ].join("\r\n"),
    );
    assert.equal(parsed.LASNA_RPC_URL, "https://rpc.example/lasna");
    assert.equal(parsed.BASE_SEPOLIA_RPC_URL, "https://rpc.example/base");
    assert.equal(parsed.UNICHAIN_SEPOLIA_RPC_URL, "https://rpc.example/uni#frag");
    assert.equal(parsed.DEPLOYER_PRIVATE_KEY, "0xabc");

    const urls = loadRpcUrls({
      env: {},
      readEnvText: () =>
        Object.entries(parsed)
          .map(([k, v]) => `${k}=${v}`)
          .join("\n"),
    });
    assert.deepEqual(urls, {
      lasna: "https://rpc.example/lasna",
      base: "https://rpc.example/base",
      unichain: "https://rpc.example/uni#frag",
    });
    assert.equal(JSON.stringify(urls).includes("0xabc"), false);
  });

  it("lets process env override the file and does not echo a set URL when another is missing", () => {
    const urls = loadRpcUrls({
      env: { LASNA_RPC_URL: "https://from-env.example/lasna" },
      readEnvText: () =>
        [
          "LASNA_RPC_URL=https://from-file.example/lasna",
          "BASE_SEPOLIA_RPC_URL=https://rpc.example/base",
          "UNICHAIN_SEPOLIA_RPC_URL=https://rpc.example/uni",
        ].join("\n"),
    });
    assert.equal(urls.lasna, "https://from-env.example/lasna");

    assert.throws(
      () =>
        loadRpcUrls({
          env: {},
          readEnvText: () => "LASNA_RPC_URL=https://secret.example/key\n",
        }),
      (error: unknown) => {
        assert.ok(error instanceof Error);
        assert.match(error.message, /BASE_SEPOLIA_RPC_URL is not set/);
        assert.equal(error.message.includes("secret.example"), false);
        return true;
      },
    );
  });
});
