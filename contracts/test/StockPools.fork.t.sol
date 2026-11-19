// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {BasketFactory} from "../src/BasketFactory.sol";
import {BasketVault} from "../src/BasketVault.sol";
import {OracleRegistry} from "../src/OracleRegistry.sol";
import {SlipstreamAdapter} from "../src/adapters/SlipstreamAdapter.sol";

/// @notice The whole protocol against the REAL tokenized stocks, Chainlink feeds and Aerodrome
///         pools listed in config/base-mainnet.json, on a fork of Base mainnet.
///
///           forge test --fork-url https://mainnet.base.org --match-contract StockPoolsForkTest
///
/// @dev The run must be started with `--fork-url`. Tokenized stocks are chain-native precompiles,
///      and Foundry only loads Base's precompiles when the run itself is forked from Base;
///      calling `vm.createSelectFork` from inside a test is not enough (stock calls then
///      revert). Without `--fork-url` this suite skips itself.
///
///      Pool prices and liquidity are live, so the assertions are deliberately loose: they
///      check the mechanics (exact backing, refunds, balances, routing), not a specific price.
contract StockPoolsForkTest is Test {
    // Field order must be alphabetical for vm.parseJson to decode into the struct.
    struct Stock {
        address feed;
        string name;
        address pool;
        string symbol;
        int24 tickSpacing;
        address token;
    }

    uint256 constant SHARE = 1e18;

    address usdc;
    Stock[] stocks;
    address[] tokens;
    uint256[] weights;

    OracleRegistry oracle;
    SlipstreamAdapter adapter;
    BasketFactory factory;
    BasketVault vault;

    address creator = makeAddr("creator");
    address investor = makeAddr("investor");
    address treasury = makeAddr("treasury");

    function setUp() public {
        if (block.chainid != 8453) {
            vm.skip(true);
            return;
        }
        string memory cfg = vm.readFile("config/base-mainnet.json");
        usdc = vm.parseJsonAddress(cfg, ".usdc");
        Stock[] memory list = abi.decode(vm.parseJson(cfg, ".stocks"), (Stock[]));

        // A week of staleness so the rebalance test also runs at weekends, when the feeds hold
        // Friday's close. The deployed registry uses the much tighter value from the config.
        oracle = new OracleRegistry(address(this), usdc, 7 days);
        adapter = new SlipstreamAdapter(address(this), vm.parseJsonAddress(cfg, ".slipstreamRouter"), usdc);
        uint256 n = list.length;
        for (uint256 i; i < n; ++i) {
            stocks.push(list[i]);
            tokens.push(list[i].token);
            weights.push(i == 0 ? 10_000 - (n - 1) * (10_000 / n) : 10_000 / n);
            oracle.setFeed(list[i].token, list[i].feed);
            adapter.setTickSpacing(list[i].token, usdc, list[i].tickSpacing);
        }
        factory = new BasketFactory(address(this), address(oracle), address(adapter), treasury, 1000, 100, 1 days);

        vm.prank(creator);
        vault = BasketVault(
            factory.createBasket("All Ten", "TEN", "Equal weight, every stock.", tokens, weights, 1000, 50)
        );

        deal(usdc, investor, 100_000e6);
        vm.prank(investor);
        IERC20(usdc).approve(address(vault), type(uint256).max);
    }

    function test_fork_stocks_configMatchesChain() public view {
        for (uint256 i; i < stocks.length; ++i) {
            (bool ok, bytes memory ret) = stocks[i].pool.staticcall(abi.encodeWithSignature("tickSpacing()"));
            assertTrue(ok, stocks[i].symbol);
            assertEq(abi.decode(ret, (int24)), stocks[i].tickSpacing, "tick spacing in config");
            assertGt(IERC20(usdc).balanceOf(stocks[i].pool), 10_000e6, "pool has at least 10k USDC");
            assertGt(IERC20(stocks[i].token).balanceOf(stocks[i].pool), 0, "pool holds the stock");
        }
    }

    function test_fork_stocks_depositBuysExactBacking() public {
        uint256 spent = _deposit(100);

        // 100 shares at a 100 USDC issue price: live pools should land within 10% of that.
        assertApproxEqRel(spent, 10_000e6, 0.1e18, "cost is near the issue price");
        assertEq(IERC20(usdc).balanceOf(investor), 100_000e6 - spent, "unused USDC refunded");
        assertEq(vault.balanceOf(investor), 100 * SHARE);
        (, uint256 basis,,) = vault.positionOf(investor);
        assertEq(basis, spent, "cost basis is what was actually paid");

        (address[] memory toks, uint256[] memory units,,) = vault.getComposition();
        for (uint256 i; i < toks.length; ++i) {
            assertEq(IERC20(toks[i]).balanceOf(address(vault)), units[i] * 100, "every share fully backed");
        }
        assertEq(IERC20(usdc).balanceOf(address(adapter)), 0, "adapter keeps nothing");
    }

    function test_fork_stocks_redeemForUsdc() public {
        uint256 spent = _deposit(100);
        uint256 before = IERC20(usdc).balanceOf(investor);

        vm.prank(investor);
        (uint256 baseOut, uint256 fee) = vault.redeem(100 * SHARE, 0, investor, new bytes[](0));

        assertEq(IERC20(usdc).balanceOf(investor), before + baseOut);
        // Buying then selling straight away loses only pool fees and price impact.
        assertLt(baseOut, spent, "a round trip cannot be profitable");
        assertApproxEqRel(baseOut, spent, 0.01e18, "round trip costs under 1%");
        assertEq(fee, 0, "no profit, no fee");
        assertEq(vault.totalSupply(), 0);
        for (uint256 i; i < tokens.length; ++i) {
            assertEq(IERC20(tokens[i]).balanceOf(address(vault)), 0, "vault sold everything");
        }
    }

    function test_fork_stocks_redeemInKindDeliversTheStocks() public {
        _deposit(100);
        vm.prank(investor);
        (address[] memory toks, uint256[] memory amounts) = vault.redeemInKind(40 * SHARE, investor);

        for (uint256 i; i < toks.length; ++i) {
            assertGt(amounts[i], 0);
            assertEq(IERC20(toks[i]).balanceOf(investor), amounts[i], "a plain wallet received the stock");
        }
        assertEq(vault.balanceOf(investor), 60 * SHARE);
    }

    /// There is no stock/stock pool, so this goes AAPL -> USDC -> AMZN inside one trade.
    function test_fork_stocks_rebalanceRoutesThroughUsdc() public {
        _deposit(100);
        address sell = tokens[0];
        address buy = tokens[1];
        uint256 buyBefore = IERC20(buy).balanceOf(address(vault));

        BasketVault.Trade[] memory trades = new BasketVault.Trade[](1);
        trades[0] =
            BasketVault.Trade({tokenIn: sell, tokenOut: buy, amountIn: type(uint256).max, minAmountOut: 0, data: ""});
        vm.prank(creator);
        try vault.rebalance(trades) {
            assertEq(IERC20(sell).balanceOf(address(vault)), 0, "sold the whole holding");
            assertGt(IERC20(buy).balanceOf(address(vault)), buyBefore, "bought more of the other");
            assertFalse(vault.isConstituent(sell));
            assertEq(vault.getTokens().length, tokens.length - 1);
            assertEq(IERC20(usdc).balanceOf(address(vault)), 0, "USDC only passed through");
            console2.log("rebalance executed through USDC");
        } catch (bytes memory reason) {
            // The one acceptable failure: live pool prices sit more than 1% from the last oracle
            // answer (possible at a weekend), and the vault correctly refuses the trade.
            assertEq(bytes4(reason), BasketVault.OracleSlippageExceeded.selector, "unexpected revert");
            console2.log("rebalance refused: pool prices are more than 1% from the oracle");
        }
    }

    function _deposit(uint256 shares) private returns (uint256 spent) {
        vm.prank(investor);
        spent = vault.deposit(shares * SHARE, shares * 115e6, investor, new bytes[](0));
    }
}
