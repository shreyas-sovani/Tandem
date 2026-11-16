// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {TandemTypes} from "../types/TandemTypes.sol";

library OrderLib {
    function orderId(
        uint256 srcChainId,
        address srcSpoke,
        address sender,
        uint256 senderNonce,
        address recipient,
        uint256 dstChainId,
        uint256 amount,
        uint16 maxFeeBps,
        uint64 deadline
    ) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                TandemTypes.ORDER_TYPEHASH_V1,
                srcChainId,
                srcSpoke,
                sender,
                senderNonce,
                recipient,
                dstChainId,
                amount,
                maxFeeBps,
                deadline
            )
        );
    }
}
