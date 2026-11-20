import type { HealthIo, RpcClient } from "./health.js";

const RPC_TIMEOUT_MS = 20_000;
const URL_TIMEOUT_MS = 15_000;

export function jsonRpc(
  url: string,
  chainLabel: string,
  fetchImpl: typeof fetch = globalThis.fetch,
): RpcClient {
  return {
    async request(method, params) {
      let response: Response;
      try {
        response = await fetchImpl(url, {
          method: "POST",
          headers: {
            "content-type": "application/json",
            "user-agent": "tandem",
          },
          body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }),
          signal: AbortSignal.timeout(RPC_TIMEOUT_MS),
        });
      } catch (error) {
        throw new Error(`${chainLabel} ${method} failed: ${redact(shortMessage(error), url)}`, {
          cause: error,
        });
      }
      if (!response.ok) {
        throw new Error(`${chainLabel} ${method} failed: HTTP ${response.status}`);
      }
      let body: unknown;
      try {
        body = await response.json();
      } catch {
        throw new Error(`${chainLabel} ${method} failed: invalid JSON`);
      }
      if (typeof body !== "object" || body === null) {
        throw new Error(`${chainLabel} ${method} failed: invalid JSON`);
      }
      if ("error" in body && body.error != null) {
        throw new Error(
          `${chainLabel} ${method} failed: ${redact(rpcErrorMessage(body.error), url)}`,
        );
      }
      if (!("result" in body)) {
        throw new Error(`${chainLabel} ${method} failed: missing result`);
      }
      return body.result;
    },
  };
}

export async function readUrl(
  url: string,
  fetchImpl: typeof fetch = globalThis.fetch,
): Promise<{ status: number }> {
  const response = await fetchImpl(url, {
    method: "GET",
    redirect: "follow",
    headers: {
      accept: "*/*",
      "user-agent": "tandem",
    },
    signal: AbortSignal.timeout(URL_TIMEOUT_MS),
  });
  try {
    await response.body?.cancel();
  } catch {
    // The status line is enough to decide reachability.
  }
  return { status: response.status };
}

export function liveIo(urls: { lasna: string; base: string; unichain: string }): HealthIo {
  return {
    lasna: jsonRpc(urls.lasna, "lasna"),
    baseSepolia: jsonRpc(urls.base, "base-sepolia"),
    unichainSepolia: jsonRpc(urls.unichain, "unichain-sepolia"),
    readUrl,
  };
}

function rpcErrorMessage(error: unknown): string {
  if (
    typeof error === "object" &&
    error !== null &&
    "message" in error &&
    typeof error.message === "string"
  ) {
    return error.message;
  }
  return "RPC error";
}

function shortMessage(error: unknown): string {
  if (error instanceof Error && error.message.trim() !== "") return error.message;
  return "request failed";
}

function redact(message: string, secret: string): string {
  const trimmed = secret.trim();
  if (trimmed.length === 0) return message;
  return message.split(trimmed).join("[rpc]");
}
