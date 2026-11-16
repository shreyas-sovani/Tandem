// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {TandemDefaults} from "../../src/config/TandemDefaults.sol";
import {FeeMath} from "../../src/libraries/FeeMath.sol";
import {HubParams} from "../../src/types/TandemTypes.sol";

contract FeeMathTest is Test {
    struct Pool {
        uint128 totalAssets;
        uint128 availableSrc;
        uint128 availableDst;
        uint16 weightSrcBps;
        uint16 weightDstBps;
    }

    struct Fees {
        uint16 baseFeeBps;
        uint16 imbalanceSlopeBps;
        uint16 rebateBps;
        uint16 minFeeBps;
        uint16 maxFeeBpsCap;
        uint128 flatFee;
    }

    uint256 internal _count;
    string internal _json;

    function test_workedExample_state1() public pure {
        (uint16 feeBps, uint256 fee, uint256 amountOut) =
            FeeMath.quoteFee(100e6, 1000e6, 5000, 5000, 500e6, 500e6, TandemDefaults.hubParams());
        assertEq(feeBps, 24);
        assertEq(fee, 240_000);
        assertEq(amountOut, 99_760_000);
    }

    function test_workedExample_state2() public pure {
        (uint16 feeBps, uint256 fee, uint256 amountOut) = FeeMath.quoteFee(
            100e6, 1_000_240_000, 5000, 5000, 400_240_000, 600_000_000, TandemDefaults.hubParams()
        );
        assertEq(feeBps, 5);
        assertEq(fee, 50_000);
        assertEq(amountOut, 99_950_000);
    }

    function test_totalAssetsZeroIsNotFillable() public pure {
        HubParams memory params = TandemDefaults.hubParams();
        params.minFeeBps = 50;
        params.flatFee = 123;
        (uint16 feeBps, uint256 fee, uint256 amountOut) =
            FeeMath.quoteFee(100e6, 0, 5000, 5000, 500e6, 500e6, params);
        assertEq(feeBps, 0);
        assertEq(fee, 0);
        assertEq(amountOut, 0);
    }

    function test_clampsFeeBps() public pure {
        HubParams memory params = TandemDefaults.hubParams();
        params.baseFeeBps = 5;
        params.imbalanceSlopeBps = 0;
        params.rebateBps = 100;
        params.minFeeBps = 0;
        params.maxFeeBpsCap = 100;

        (uint16 atFloor,,) = FeeMath.quoteFee(1e6, 1000e6, 5000, 5000, 0, 1000e6, params);
        assertEq(atFloor, 0);

        params.minFeeBps = 20;
        (uint16 raised, uint256 fee, uint256 amountOut) =
            FeeMath.quoteFee(1e6, 1000e6, 5000, 5000, 0, 1000e6, params);
        assertEq(raised, 20);
        assertEq(fee, 2_000);
        assertEq(amountOut, 998_000);

        params = TandemDefaults.hubParams();
        params.baseFeeBps = 50;
        params.imbalanceSlopeBps = 200;
        params.rebateBps = 0;
        params.minFeeBps = 0;
        params.maxFeeBpsCap = 10_000;
        (uint16 unclamped,,) = FeeMath.quoteFee(100e6, 1000e6, 5000, 5000, 500e6, 0, params);
        assertEq(unclamped, 250);

        params.maxFeeBpsCap = 100;
        (uint16 capped, uint256 cappedFee, uint256 cappedOut) =
            FeeMath.quoteFee(100e6, 1000e6, 5000, 5000, 500e6, 0, params);
        assertEq(capped, 100);
        assertEq(cappedFee, 1_000_000);
        assertEq(cappedOut, 99_000_000);
    }

    function test_amountOutZeroWhenFeeConsumesAmount() public pure {
        HubParams memory params = TandemDefaults.hubParams();
        params.baseFeeBps = 10_000;
        params.imbalanceSlopeBps = 0;
        params.rebateBps = 0;
        params.minFeeBps = 0;
        params.maxFeeBpsCap = 10_000;
        (uint16 feeBps, uint256 fee, uint256 amountOut) =
            FeeMath.quoteFee(5e6, 1000e6, 5000, 5000, 500e6, 500e6, params);
        assertEq(feeBps, 10_000);
        assertEq(fee, 5e6);
        assertEq(amountOut, 0);

        params.baseFeeBps = 0;
        params.maxFeeBpsCap = 100;
        params.flatFee = 100;
        (feeBps, fee, amountOut) = FeeMath.quoteFee(50, 1000e6, 5000, 5000, 500e6, 500e6, params);
        assertEq(feeBps, 0);
        assertEq(fee, 100);
        assertEq(amountOut, 0);
    }

    function test_ratioBoundaries() public pure {
        HubParams memory params = TandemDefaults.hubParams();

        // Zero destination weight: target is 0, so the shortfall ratio is 100%.
        (uint16 feeBps, uint256 fee, uint256 amountOut) =
            FeeMath.quoteFee(100e6, 1000e6, 10_000, 0, 1000e6, 0, params);
        assertEq(feeBps, 100);
        assertEq(fee, 1_000_000);
        assertEq(amountOut, 99_000_000);

        // Zero source weight: no rebate, even when the source balance is empty.
        (feeBps, fee, amountOut) = FeeMath.quoteFee(100e6, 1000e6, 0, 10_000, 0, 1000e6, params);
        assertEq(feeBps, 14);
        assertEq(fee, 140_000);
        assertEq(amountOut, 99_860_000);

        // Gross amount larger than destination inventory floors dstAfter at 0.
        (feeBps, fee, amountOut) = FeeMath.quoteFee(100e6, 1000e6, 5000, 5000, 500e6, 50e6, params);
        assertEq(feeBps, 100);
        assertEq(fee, 1_000_000);
        assertEq(amountOut, 99_000_000);
    }

    function testFuzz_feeMonotonicAndBounded(
        uint128 amountA,
        uint128 amountB,
        Pool memory pool,
        Fees memory fees
    ) public pure {
        vm.assume(pool.totalAssets > 0);
        vm.assume(fees.minFeeBps <= fees.maxFeeBpsCap);

        uint256 lo = amountA;
        uint256 hi = amountB;
        if (lo > hi) (lo, hi) = (hi, lo);

        (, uint256 feeLo) = _assertQuote(lo, pool, fees);
        (, uint256 feeHi) = _assertQuote(hi, pool, fees);
        assertGe(feeHi, feeLo);
    }

    function _assertQuote(uint256 amount, Pool memory pool, Fees memory fees)
        internal
        pure
        returns (uint16 feeBps, uint256 fee)
    {
        uint256 amountOut;
        (feeBps, fee, amountOut) = _quote(amount, pool, fees);
        assertGe(feeBps, fees.minFeeBps);
        assertLe(feeBps, fees.maxFeeBpsCap);
        assertEq(amountOut, amount > fee ? amount - fee : 0);
    }

    function _quote(uint256 amount, Pool memory pool, Fees memory fees)
        internal
        pure
        returns (uint16 feeBps, uint256 fee, uint256 amountOut)
    {
        HubParams memory params = _params(fees);
        return FeeMath.quoteFee(
            amount,
            pool.totalAssets,
            pool.weightSrcBps,
            pool.weightDstBps,
            pool.availableSrc,
            pool.availableDst,
            params
        );
    }

    function _params(Fees memory fees) internal pure returns (HubParams memory params) {
        params = TandemDefaults.hubParams();
        params.baseFeeBps = fees.baseFeeBps;
        params.imbalanceSlopeBps = fees.imbalanceSlopeBps;
        params.rebateBps = fees.rebateBps;
        params.minFeeBps = fees.minFeeBps;
        params.maxFeeBpsCap = fees.maxFeeBpsCap;
        params.flatFee = fees.flatFee;
    }

    function test_writesGoldenVectors() public {
        _json = "[";
        _recordAnchors();
        _recordGrid();
        _json = string.concat(_json, "]");
        assertGe(_count, 50);
        vm.writeJson(_json, "test/vectors/feemath.json");
        _assertVector(0, "amount", "100000000");
        _assertVector(0, "totalAssets", "1000000000");
        _assertVector(0, "weightSrcBps", "5000");
        _assertVector(0, "weightDstBps", "5000");
        _assertVector(0, "availableSrc", "500000000");
        _assertVector(0, "availableDst", "500000000");
        _assertVector(0, "feeBps", "24");
        _assertVector(0, "fee", "240000");
        _assertVector(0, "amountOut", "99760000");
        _assertVector(1, "feeBps", "5");
        _assertVector(1, "totalAssets", "1000240000");
        _assertVector(1, "availableSrc", "400240000");
        _assertVector(1, "availableDst", "600000000");
        _assertVector(1, "amount", "100000000");
    }

    function _recordAnchors() internal {
        HubParams memory defaults = TandemDefaults.hubParams();
        _record(100e6, 1000e6, 5000, 5000, 500e6, 500e6, defaults);
        _record(100e6, 1_000_240_000, 5000, 5000, 400_240_000, 600_000_000, defaults);
        _record(100e6, 0, 5000, 5000, 500e6, 500e6, defaults);
        _recordCapped();
        _recordFloored();
        _recordConsumes();
    }

    function _recordCapped() internal {
        HubParams memory params = TandemDefaults.hubParams();
        params.baseFeeBps = 50;
        params.imbalanceSlopeBps = 200;
        params.rebateBps = 0;
        params.maxFeeBpsCap = 100;
        _record(100e6, 1000e6, 5000, 5000, 500e6, 0, params);
    }

    function _recordFloored() internal {
        HubParams memory params = TandemDefaults.hubParams();
        params.baseFeeBps = 5;
        params.imbalanceSlopeBps = 0;
        params.rebateBps = 100;
        params.minFeeBps = 20;
        _record(1e6, 1000e6, 5000, 5000, 0, 1000e6, params);
    }

    function _recordConsumes() internal {
        HubParams memory params = TandemDefaults.hubParams();
        params.baseFeeBps = 10_000;
        params.imbalanceSlopeBps = 0;
        params.rebateBps = 0;
        params.minFeeBps = 0;
        params.maxFeeBpsCap = 10_000;
        _record(5e6, 1000e6, 5000, 5000, 500e6, 500e6, params);
    }

    function _recordGrid() internal {
        HubParams memory defaults = TandemDefaults.hubParams();
        uint256[5] memory amounts = [uint256(1), 1e6, 50e6, 100e6, 400e6];
        uint16[5] memory srcWeights = [uint16(0), 2500, 5000, 7500, 10_000];
        uint16[5] memory dstWeights = [uint16(10_000), 7500, 5000, 2500, 0];
        for (uint256 i = 0; i < amounts.length; ++i) {
            for (uint256 w = 0; w < srcWeights.length; ++w) {
                _recordShape(amounts[i], srcWeights[w], dstWeights[w], defaults);
            }
        }
    }

    function _recordShape(
        uint256 amount,
        uint16 weightSrcBps,
        uint16 weightDstBps,
        HubParams memory defaults
    ) internal {
        _record(amount, 1000e6, weightSrcBps, weightDstBps, 500e6, 500e6, defaults);
        _record(amount, 1000e6, weightSrcBps, weightDstBps, 900e6, 100e6, defaults);
        _record(amount, 1000e6, weightSrcBps, weightDstBps, 1000e6, 0, defaults);
    }

    function _assertVector(uint256 index, string memory key, string memory expected) internal view {
        string memory raw = vm.readFile("test/vectors/feemath.json");
        string memory path = string.concat("[", vm.toString(index), "].", key);
        assertEq(vm.parseJsonString(raw, path), expected);
    }

    function _record(
        uint256 amount,
        uint256 totalAssets,
        uint16 weightSrcBps,
        uint16 weightDstBps,
        uint256 availableSrc,
        uint256 availableDst,
        HubParams memory params
    ) internal {
        (uint16 feeBps, uint256 fee, uint256 amountOut) = FeeMath.quoteFee(
            amount, totalAssets, weightSrcBps, weightDstBps, availableSrc, availableDst, params
        );
        string memory id = vm.toString(_count);
        _put(id, "amount", amount);
        _put(id, "totalAssets", totalAssets);
        _put(id, "weightSrcBps", weightSrcBps);
        _put(id, "weightDstBps", weightDstBps);
        _put(id, "availableSrc", availableSrc);
        _put(id, "availableDst", availableDst);
        _put(id, "flatFee", params.flatFee);
        _put(id, "baseFeeBps", params.baseFeeBps);
        _put(id, "imbalanceSlopeBps", params.imbalanceSlopeBps);
        _put(id, "rebateBps", params.rebateBps);
        _put(id, "minFeeBps", params.minFeeBps);
        _put(id, "maxFeeBpsCap", params.maxFeeBpsCap);
        _put(id, "feeBps", feeBps);
        _put(id, "fee", fee);
        string memory obj = _put(id, "amountOut", amountOut);
        if (_count != 0) _json = string.concat(_json, ",");
        _json = string.concat(_json, obj);
        _count++;
    }

    function _put(string memory id, string memory key, uint256 value)
        internal
        returns (string memory)
    {
        return vm.serializeString(id, key, vm.toString(value));
    }
}
