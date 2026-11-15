// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SlipstreamAdapter} from "../src/adapters/SlipstreamAdapter.sol";

/// @notice Fork test of the Slipstream adapter against Base mainnet. Runs when the test run is
///         forked from Base, or when BASE_RPC_URL is set; otherwise it skips itself. Either of:
///
///           forge test --fork-url https://mainnet.base.org --match-contract ForkTest
///           BASE_RPC_URL=https://mainnet.base.org forge test --match-contract SlipstreamAdapterForkTest
///
/// @dev It uses the same router and pool factory the tokenized-stock pools live in, but trades
///      WETH, cbBTC and USDC rather than a stock, on purpose. Tokenized stocks on Base are
///      chain-native precompiles (their "code" is the single byte 0xef), which Foundry's local
///      EVM cannot execute, so stock pools cannot be simulated on a fork. These tests prove the
///      adapter's router integration, including the two-hop route through USDC that a
///      stock-to-stock rebalance takes. The stock pools themselves are exercised by the live
///      dry run, `npm run simulate:base` in ./web.
contract SlipstreamAdapterForkTest is Test {
    // The Slipstream router whose factory (0x9CB2...7a76) holds the stock/USDC pools.
    address constant ROUTER = 0x9Ee35Bf1bd69a03c6F0393582030fCe8Bb93D418;
    address constant USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
    address constant WETH = 0x4200000000000000000000000000000000000006;
    address constant CBBTC = 0xcbB7C0000aB88B473b1f5aFd9ef808440eed33Bf;
    int24 constant TICK_SPACING = 50;

    SlipstreamAdapter adapter;
    address trader = makeAddr("trader");

    function setUp() public {
        // Already on a Base fork (the run was started with --fork-url)? Use it. Otherwise fork
        // from BASE_RPC_URL, and skip if that is not set either.
        if (block.chainid != 8453) {
            string memory rpc = vm.envOr("BASE_RPC_URL", string(""));
            if (bytes(rpc).length == 0) {
                vm.skip(true);
                return;
            }
            vm.createSelectFork(rpc);
        }
        adapter = new SlipstreamAdapter(address(this), ROUTER, USDC);
        adapter.setTickSpacing(USDC, WETH, TICK_SPACING);
        adapter.setTickSpacing(USDC, CBBTC, TICK_SPACING);
        deal(USDC, trader, 10_000e6);
        deal(WETH, trader, 1 ether);
        vm.startPrank(trader);
        IERC20(USDC).approve(address(adapter), type(uint256).max);
        IERC20(WETH).approve(address(adapter), type(uint256).max);
        vm.stopPrank();
    }

    function test_fork_swapExactIn() public {
        vm.prank(trader);
        uint256 out = adapter.swapExactIn(USDC, WETH, 1_000e6, 1, trader, "");
        assertGt(out, 0);
        assertEq(IERC20(WETH).balanceOf(trader), 1 ether + out);
        assertEq(IERC20(USDC).balanceOf(trader), 9_000e6);
        assertEq(IERC20(USDC).balanceOf(address(adapter)), 0, "adapter keeps nothing");
    }

    function test_fork_swapExactOut_refundsUnusedInput() public {
        vm.prank(trader);
        uint256 spent = adapter.swapExactOut(USDC, WETH, 0.1 ether, 10_000e6, trader, "");
        assertEq(IERC20(WETH).balanceOf(trader), 1.1 ether);
        assertEq(IERC20(USDC).balanceOf(trader), 10_000e6 - spent);
        assertEq(IERC20(USDC).balanceOf(address(adapter)), 0, "adapter keeps nothing");
    }

    function test_fork_routeHintOverridesDefault() public {
        vm.prank(trader);
        uint256 out = adapter.swapExactIn(USDC, WETH, 100e6, 1, trader, abi.encode(TICK_SPACING));
        assertGt(out, 0);
    }

    /// WETH and cbBTC have no configured direct pool, so the adapter goes WETH -> USDC -> cbBTC.
    function test_fork_twoHopThroughHub_exactIn() public {
        vm.prank(trader);
        uint256 out = adapter.swapExactIn(WETH, CBBTC, 0.5 ether, 1, trader, "");
        assertGt(out, 0);
        assertEq(IERC20(CBBTC).balanceOf(trader), out);
        assertEq(IERC20(WETH).balanceOf(trader), 0.5 ether);
        assertEq(IERC20(USDC).balanceOf(trader), 10_000e6, "the hub token only passes through");
        assertEq(IERC20(WETH).balanceOf(address(adapter)), 0, "adapter keeps nothing");
        assertEq(IERC20(USDC).balanceOf(address(adapter)), 0, "adapter keeps nothing");
    }

    function test_fork_twoHopThroughHub_exactOut() public {
        vm.prank(trader);
        uint256 spent = adapter.swapExactOut(WETH, CBBTC, 0.001e8, 1 ether, trader, "");
        assertGt(spent, 0);
        assertEq(IERC20(CBBTC).balanceOf(trader), 0.001e8);
        assertEq(IERC20(WETH).balanceOf(trader), 1 ether - spent, "unused input refunded");
        assertEq(IERC20(WETH).balanceOf(address(adapter)), 0, "adapter keeps nothing");
    }

    function test_fork_revertsWithoutRoute() public {
        // An explicit zero hint falls through to the configured routes; AERO has none.
        address aero = 0x940181a94A35A4569E4529A3CDfB74e38FD98631;
        vm.prank(trader);
        vm.expectRevert(abi.encodeWithSelector(SlipstreamAdapter.NoRoute.selector, WETH, aero));
        adapter.swapExactIn(WETH, aero, 1, 0, trader, "");
    }
}
