// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {TandemHandler} from "./handlers/TandemHandler.sol";

/// @notice PRD §15.2 `TandemInvariant`. One campaign: safety ghosts, then heal to a terminal book.
contract TandemInvariant is Test {
    TandemHandler internal handler;

    function setUp() public {
        handler = new TandemHandler();
        handler.setUp();

        bytes4[] memory selectors = new bytes4[](8);
        selectors[0] = handler.act_bridge.selector;
        selectors[1] = handler.act_addLiquidity.selector;
        selectors[2] = handler.act_reannounceDeposit.selector;
        selectors[3] = handler.act_requestRefund.selector;
        selectors[4] = handler.act_poke.selector;
        selectors[5] = handler.act_warp.selector;
        selectors[6] = handler.act_pump.selector;
        selectors[7] = handler.act_heal.selector;

        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        excludeContract(address(handler.tandemHub()));
        excludeContract(address(handler.spokeBase()));
        excludeContract(address(handler.spokeUni()));
        excludeContract(address(handler.system()));
        excludeContract(address(handler.baseToken()));
        excludeContract(address(handler.uniToken()));
        excludeContract(address(handler.baseProxy()));
        excludeContract(address(handler.uniProxy()));
        excludeContract(address(handler.clock()));
    }

    function invariant_tandem() public {
        handler.checkAll();
    }
}
