// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";
import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";

/// @notice Compile probe for reactive-lib-omni @ 3ade0dcf (PRD R2). `react` is `calldata`, matching IReactive.
contract R2ReactiveProbe is AbstractReactive {
    uint256 public seen;

    function react(IReactive.LogRecord calldata log_) external override onlySystem {
        seen = log_.chainId;
    }
}

contract R2CallbackProbe is AbstractCallback {
    constructor(IPayable callbackProxy_, address callbackSender_)
        AbstractCallback(callbackProxy_, callbackSender_)
    {}
}

contract R2ProbeTest is Test {
    function test_pairDeploysAndReactAcceptsCalldataLog() public {
        R2ReactiveProbe reactive = new R2ReactiveProbe();
        R2CallbackProbe callbackProbe =
            new R2CallbackProbe(IPayable(payable(address(0xBEEF))), address(reactive));

        IReactive.LogRecord memory logRecord;
        logRecord.chainId = 84532;

        vm.prank(address(0x8888888888888888888888888888888888888888));
        reactive.react(logRecord);

        assertEq(reactive.seen(), 84532);
        assertEq(callbackProbe._CALLBACK_SENDER(), address(reactive));
    }
}
