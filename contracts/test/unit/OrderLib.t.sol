// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {OrderLib} from "../../src/libraries/OrderLib.sol";
import {TandemTypes} from "../../src/types/TandemTypes.sol";

contract OrderLibTest is Test {
    struct Sample {
        uint256 srcChainId;
        address srcSpoke;
        address sender;
        uint256 senderNonce;
        address recipient;
        uint256 dstChainId;
        uint256 amount;
        uint16 maxFeeBps;
        uint64 deadline;
    }

    Sample[] internal _samples;

    function test_matchesAbiEncodeAndBindsEveryField() public {
        Sample memory base = _base();
        bytes32 id = _id(base);
        assertEq(id, _manual(base));
        assertEq(id, _id(base));

        _samples.push(base);
        _expectChange(base, 0);
        _expectChange(base, 1);
        _expectChange(base, 2);
        _expectChange(base, 3);
        _expectChange(base, 4);
        _expectChange(base, 5);
        _expectChange(base, 6);
        _expectChange(base, 7);
        _expectChange(base, 8);

        string memory json = "[";
        for (uint256 i = 0; i < _samples.length; i++) {
            if (i != 0) json = string.concat(json, ",");
            json = string.concat(json, _object(_samples[i]));
        }
        json = string.concat(json, "]");
        vm.writeJson(json, "test/vectors/orderlib.json");

        string memory raw = vm.readFile("test/vectors/orderlib.json");
        bytes32 written = vm.parseJsonBytes32(raw, "[0].orderId");
        assertEq(written, id);
        assertEq(_samples.length, 10);
    }

    function _base() internal pure returns (Sample memory sample) {
        sample = Sample({
            srcChainId: 84532,
            srcSpoke: address(0x1111111111111111111111111111111111111111),
            sender: address(0x2222222222222222222222222222222222222222),
            senderNonce: 7,
            recipient: address(0x3333333333333333333333333333333333333333),
            dstChainId: 1301,
            amount: 1_000_000,
            maxFeeBps: 25,
            deadline: 1_800_000_000
        });
    }

    function _expectChange(Sample memory base, uint256 field) internal {
        Sample memory mutated = abi.decode(abi.encode(base), (Sample));
        if (field == 0) mutated.srcChainId = 1301;
        else if (field == 1) mutated.srcSpoke = address(0x4444444444444444444444444444444444444444);
        else if (field == 2) mutated.sender = address(0x5555555555555555555555555555555555555555);
        else if (field == 3) mutated.senderNonce = 8;
        else if (field == 4) mutated.recipient = address(0x6666666666666666666666666666666666666666);
        else if (field == 5) mutated.dstChainId = 84532;
        else if (field == 6) mutated.amount = 2_000_000;
        else if (field == 7) mutated.maxFeeBps = 26;
        else mutated.deadline = 1_800_000_001;
        assertTrue(_id(base) != _id(mutated));
        _samples.push(mutated);
    }

    function _id(Sample memory sample) internal pure returns (bytes32) {
        return OrderLib.orderId(
            sample.srcChainId,
            sample.srcSpoke,
            sample.sender,
            sample.senderNonce,
            sample.recipient,
            sample.dstChainId,
            sample.amount,
            sample.maxFeeBps,
            sample.deadline
        );
    }

    function _manual(Sample memory sample) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                TandemTypes.ORDER_TYPEHASH_V1,
                sample.srcChainId,
                sample.srcSpoke,
                sample.sender,
                sample.senderNonce,
                sample.recipient,
                sample.dstChainId,
                sample.amount,
                sample.maxFeeBps,
                sample.deadline
            )
        );
    }

    function _object(Sample memory sample) internal pure returns (string memory) {
        return string.concat(
            '{"srcChainId":"',
            vm.toString(sample.srcChainId),
            '","srcSpoke":"',
            vm.toString(sample.srcSpoke),
            '","sender":"',
            vm.toString(sample.sender),
            '","senderNonce":"',
            vm.toString(sample.senderNonce),
            '","recipient":"',
            vm.toString(sample.recipient),
            '","dstChainId":"',
            vm.toString(sample.dstChainId),
            '","amount":"',
            vm.toString(sample.amount),
            '","maxFeeBps":"',
            vm.toString(sample.maxFeeBps),
            '","deadline":"',
            vm.toString(sample.deadline),
            '","orderId":"',
            vm.toString(_id(sample)),
            '"}'
        );
    }
}
