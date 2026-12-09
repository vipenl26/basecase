// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {VmSafe} from "forge-std/Vm.sol";
import {BasketFactory} from "../src/BasketFactory.sol";
import {BasketVault} from "../src/BasketVault.sol";
import {OracleRegistry} from "../src/OracleRegistry.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockAggregator} from "../src/mocks/MockAggregator.sol";
import {MockDex} from "../src/mocks/MockDex.sol";

/// @title MockDeployment
/// @notice Shared by DeployLocal (Anvil) and DeployTestnet (Base Sepolia): deploys the protocol
///         with mock USDC, ten mock tokenized stocks, settable price feeds and a mock DEX, then
///         launches three sample baskets, two sample creator coins (baskets launched by fictional
///         influencers under their own names) and makes one sample investment.
/// @dev Every mock is an open faucet or settable by anyone. That is the point of the demo, and
///      it is why these contracts must never be used with real assets.
abstract contract MockDeployment is Script {
    struct Stock {
        string symbol;
        string name;
        int256 price; // USD, 8 decimals
        address token;
        address feed;
    }

    struct Accounts {
        uint256 deployerKey;
        uint256 creatorKey;
        uint256 investorKey;
        /// accounts that receive 100,000 mock USDC
        address[] funded;
        /// creators of the two sample creator coins (fictional personas)
        uint256 lilyKingKey;
        uint256 realBullKey;
    }

    Stock[] stocks;
    MockERC20 usdc;
    OracleRegistry oracle;
    MockDex dex;
    BasketFactory factory;
    uint256 deployBlock;

    function _deployMocks(Accounts memory a, uint32 maxStaleness) internal {
        address deployer = vm.addr(a.deployerKey);
        address investor = vm.addr(a.investorKey);
        deployBlock = block.number;

        // Same tickers, decimals and (roughly) prices as the real Coinbase tokenized stocks on Base.
        stocks.push(Stock("NVDAc", "NVIDIA Corporation", 160_76543559, address(0), address(0)));
        stocks.push(Stock("AAPLc", "Apple Inc.", 355_58500000, address(0), address(0)));
        stocks.push(Stock("MSFTc", "Microsoft Corporation", 522_40500000, address(0), address(0)));
        stocks.push(Stock("GOOGLc", "Alphabet Inc.", 294_89116703, address(0), address(0)));
        stocks.push(Stock("AMZNc", "Amazon.com Inc.", 265_44725000, address(0), address(0)));
        stocks.push(Stock("METAc", "Meta Platforms Inc.", 638_54030616, address(0), address(0)));
        stocks.push(Stock("TSLAc", "Tesla Inc.", 387_79300000, address(0), address(0)));
        stocks.push(Stock("MSTRc", "Strategy Inc.", 109_50000000, address(0), address(0)));
        stocks.push(Stock("SNDKc", "Sandisk Corporation", 866_83100000, address(0), address(0)));
        stocks.push(Stock("SPCXc", "SpaceX", 136_54000000, address(0), address(0)));

        vm.startBroadcast(a.deployerKey);
        usdc = new MockERC20("USD Coin (mock)", "USDC", 6);
        // Mock feeds only update when someone pokes them, so allow a long staleness window.
        oracle = new OracleRegistry(deployer, address(usdc), maxStaleness);
        for (uint256 i; i < stocks.length; ++i) {
            Stock storage s = stocks[i];
            s.token = address(new MockERC20(s.name, s.symbol, 8));
            s.feed = address(new MockAggregator(string.concat("Mock ", s.symbol), s.price));
            oracle.setFeed(s.token, s.feed);
        }
        dex = new MockDex(address(oracle), 30); // 0.30% per swap
        // Protocol keeps 10% of performance fees; rebalances within 1% of oracle; 60s cooldown for demos.
        factory = new BasketFactory(deployer, address(oracle), address(dex), deployer, 1_000, 100, 60);
        for (uint256 i; i < a.funded.length; ++i) {
            usdc.mint(a.funded[i], 100_000e6);
        }
        vm.stopBroadcast();

        vm.startBroadcast(a.creatorKey);
        address aiBasket = _create(
            "AI Compute Leaders",
            "AICOMP",
            "The companies selling the picks and shovels of the AI build-out: chips, cloud and models.",
            _tokens3("NVDAc", "MSFTc", "GOOGLc"),
            _weights3(4_000, 3_000, 3_000),
            1_000, // 10% of profit
            50 // plus 0.5% a year
        );
        _create(
            "High Beta Frontier",
            "FRONTIER",
            "Concentrated, volatile bets on electrification, space and bitcoin treasuries.",
            _tokens3("TSLAc", "SPCXc", "MSTRc"),
            _weights3(4_000, 3_500, 2_500),
            1_500, // 15% of profit, no holding fee
            0
        );
        address[] memory core = new address[](4);
        core[0] = _token("AAPLc");
        core[1] = _token("AMZNc");
        core[2] = _token("METAc");
        core[3] = address(usdc);
        uint256[] memory coreWeights = new uint256[](4);
        coreWeights[0] = 3_000;
        coreWeights[1] = 3_000;
        coreWeights[2] = 2_000;
        coreWeights[3] = 2_000;
        _create(
            "Consumer Core + Cash",
            "CORECASH",
            "Three consumer platforms with a 20% USDC cushion to rebalance into dips.",
            core,
            coreWeights,
            0, // no profit share
            100 // 1% a year, like a classic fund
        );
        // The creator puts their own money into their flagship basket: skin in the game.
        usdc.approve(aiBasket, type(uint256).max);
        BasketVault(aiBasket).deposit(10e18, 1_050e6, vm.addr(a.creatorKey), new bytes[](0));
        vm.stopBroadcast();

        // Creator coins: an influencer launches a token under their own name, backed by stocks,
        // and buys a stake in it first. The personas are fictional.
        vm.startBroadcast(a.lilyKingKey);
        address lily = _create(
            "Lily King",
            "LILY",
            "Calls the next mania before it blooms. High-momentum names, with a 20% cash buffer to buy when the bloom fades.",
            _tokens4("TSLAc", "MSTRc", "SPCXc", address(0)),
            _weights4(3_000, 2_500, 2_500, 2_000),
            1_000, // 10% of profit
            100 // plus 1% a year
        );
        usdc.approve(lily, type(uint256).max);
        BasketVault(lily).deposit(20e18, 2_100e6, vm.addr(a.lilyKingKey), new bytes[](0));
        vm.stopBroadcast();

        vm.startBroadcast(a.realBullKey);
        address bull = _create(
            "RealBull",
            "BULL",
            "Never selling. Concentrated conviction in the megacaps building the future.",
            _tokens4("NVDAc", "METAc", "AMZNc", "GOOGLc"),
            _weights4(3_500, 2_500, 2_000, 2_000),
            1_500, // 15% of profit
            50 // plus 0.5% a year
        );
        usdc.approve(bull, type(uint256).max);
        BasketVault(bull).deposit(50e18, 5_200e6, vm.addr(a.realBullKey), new bytes[](0));
        vm.stopBroadcast();

        // A first outside investment so the app has something to show.
        vm.startBroadcast(a.investorKey);
        if (a.investorKey != a.creatorKey) usdc.approve(aiBasket, type(uint256).max);
        BasketVault(aiBasket).deposit(25e18, 2_600e6, investor, new bytes[](0));
        vm.stopBroadcast();

        console2.log("factory", address(factory));
        console2.log("baskets", factory.basketCount());
    }

    function _create(
        string memory name,
        string memory symbol,
        string memory description,
        address[] memory tokens,
        uint256[] memory weights,
        uint16 profitShareBps,
        uint16 holdingFeeBps
    ) private returns (address) {
        return factory.createBasket(name, symbol, description, tokens, weights, profitShareBps, holdingFeeBps);
    }

    function _token(string memory symbol) private view returns (address) {
        for (uint256 i; i < stocks.length; ++i) {
            if (keccak256(bytes(stocks[i].symbol)) == keccak256(bytes(symbol))) return stocks[i].token;
        }
        revert("unknown symbol");
    }

    function _tokens3(string memory a, string memory b, string memory c) private view returns (address[] memory t) {
        t = new address[](3);
        t[0] = _token(a);
        t[1] = _token(b);
        t[2] = _token(c);
    }

    /// @dev Three stocks plus a fourth: a stock symbol, or USDC when `d` is passed as address(0).
    function _tokens4(string memory a, string memory b, string memory c, address d)
        private
        view
        returns (address[] memory t)
    {
        t = new address[](4);
        t[0] = _token(a);
        t[1] = _token(b);
        t[2] = _token(c);
        t[3] = d == address(0) ? address(usdc) : d;
    }

    function _tokens4(string memory a, string memory b, string memory c, string memory d)
        private
        view
        returns (address[] memory t)
    {
        t = _tokens4(a, b, c, _token(d));
    }

    function _weights4(uint256 a, uint256 b, uint256 c, uint256 d) private pure returns (uint256[] memory w) {
        w = new uint256[](4);
        w[0] = a;
        w[1] = b;
        w[2] = c;
        w[3] = d;
    }

    function _weights3(uint256 a, uint256 b, uint256 c) private pure returns (uint256[] memory w) {
        w = new uint256[](3);
        w[0] = a;
        w[1] = b;
        w[2] = c;
    }

    /// @notice Writes deployments/<chainId>.json for the web app.
    /// @param local true for Anvil: the app then offers its built-in test accounts
    function _writeDeployment(bool local) internal {
        string memory list;
        for (uint256 i; i < stocks.length; ++i) {
            Stock storage s = stocks[i];
            list = string.concat(
                list,
                i == 0 ? "" : ",",
                '\n    {"symbol":"',
                s.symbol,
                '","name":"',
                s.name,
                '","token":"',
                vm.toString(s.token),
                '","feed":"',
                vm.toString(s.feed),
                '"}'
            );
        }
        string memory json = string.concat(
            '{\n  "chainId": ',
            vm.toString(block.chainid),
            ',\n  "local": ',
            local ? "true" : "false",
            ',\n  "mock": true,\n  "deployBlock": ',
            vm.toString(deployBlock),
            ',\n  "factory": "',
            vm.toString(address(factory)),
            '",\n  "oracle": "',
            vm.toString(address(oracle)),
            '",\n  "swapAdapter": "',
            vm.toString(address(dex)),
            '",\n  "usdc": "',
            vm.toString(address(usdc)),
            '",\n  "stocks": [',
            list,
            "\n  ]\n}\n"
        );
        // Only record addresses that really exist. A run without --broadcast is a rehearsal.
        if (vm.isContext(VmSafe.ForgeContext.ScriptBroadcast) || vm.isContext(VmSafe.ForgeContext.ScriptResume)) {
            vm.writeFile(string.concat("deployments/", vm.toString(block.chainid), ".json"), json);
        } else {
            console2.log("Rehearsal only (no --broadcast): deployments file not written.");
        }
    }
}
