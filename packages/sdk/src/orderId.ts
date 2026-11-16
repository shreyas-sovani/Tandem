import { encodeAbiParameters, keccak256, stringToHex, type Address, type Hex } from "viem";

/**
 * Preimage of `TandemTypes.ORDER_TYPEHASH_V1`.
 * `abi.encode` then `keccak256`, matching `OrderLib.orderId`.
 */
const ORDER_TYPE_STRING =
  "TandemOrderV1(uint256 srcChainId,address srcSpoke,address sender,uint256 senderNonce,address recipient,uint256 dstChainId,uint256 amount,uint16 maxFeeBps,uint64 deadline)";

/** `keccak256` of {@link ORDER_TYPE_STRING}. Same bytes as the Solidity constant. */
export const ORDER_TYPEHASH_V1: Hex = keccak256(stringToHex(ORDER_TYPE_STRING));

/**
 * Content-bound order id. Identical to `OrderLib.orderId`.
 * `maxFeeBps` is a `uint16` and `deadline` is a `uint64`; both are encoded as full words.
 */
export function computeOrderId(
  srcChainId: bigint,
  srcSpoke: Address,
  sender: Address,
  senderNonce: bigint,
  recipient: Address,
  dstChainId: bigint,
  amount: bigint,
  maxFeeBps: bigint,
  deadline: bigint,
): Hex {
  return keccak256(
    encodeAbiParameters(
      [
        { type: "bytes32" },
        { type: "uint256" },
        { type: "address" },
        { type: "address" },
        { type: "uint256" },
        { type: "address" },
        { type: "uint256" },
        { type: "uint256" },
        { type: "uint16" },
        { type: "uint64" },
      ],
      [
        ORDER_TYPEHASH_V1,
        srcChainId,
        srcSpoke,
        sender,
        senderNonce,
        recipient,
        dstChainId,
        amount,
        uint16(maxFeeBps, "maxFeeBps"),
        deadline,
      ],
    ),
  );
}

function uint16(value: bigint, label: string): number {
  if (value < 0n || value > 65_535n) {
    throw new Error(`${label} must fit in uint16`);
  }
  return Number(value);
}
