import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { loadBenchPrivateKeys, loadRpcUrls, loadWsUrls, parseEnvFile } from "./env.js";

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

  it("loads websocket URLs and bench keys without accepting the deployer key", () => {
    const bench = `0x${"ab".repeat(32)}`;
    const urls = loadWsUrls({
      env: {},
      readEnvText: () =>
        "BASE_SEPOLIA_WS_URL=wss://example.test/base\nUNICHAIN_SEPOLIA_WS_URL=wss://example.test/uni\n",
    });
    assert.deepEqual(urls, {
      base: "wss://example.test/base",
      unichain: "wss://example.test/uni",
    });

    const keys = loadBenchPrivateKeys({
      env: {},
      readEnvText: () => `BENCH_PRIVATE_KEYS=${bench},0x${"cd".repeat(32)}\n`,
    });
    assert.equal(keys.length, 2);
    assert.equal(keys[0], bench);

    assert.throws(
      () =>
        loadBenchPrivateKeys({
          env: { DEPLOYER_PRIVATE_KEY: bench },
          readEnvText: () => `BENCH_PRIVATE_KEYS=${bench}\n`,
        }),
      (error: unknown) => {
        assert.ok(error instanceof Error);
        assert.match(error.message, /must not include DEPLOYER_PRIVATE_KEY or DEMO_PRIVATE_KEY/);
        assert.equal(error.message.includes(bench), false);
        return true;
      },
    );

    assert.throws(
      () =>
        loadBenchPrivateKeys({
          env: {},
          readEnvText: () => "BENCH_PRIVATE_KEYS=0xnot-a-key\n",
        }),
      (error: unknown) => {
        assert.ok(error instanceof Error);
        assert.match(error.message, /invalid key/);
        assert.equal(error.message.includes("not-a-key"), false);
        return true;
      },
    );
  });
});
