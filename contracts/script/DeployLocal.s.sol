// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {BasketFactory} from "../src/BasketFactory.sol";
import {BasketVault} from "../src/BasketVault.sol";
import {OracleRegistry} from "../src/OracleRegistry.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockAggregator} from "../src/mocks/MockAggregator.sol";
import {MockDex} from "../src/mocks/MockDex.sol";

/// @title DeployLocal
/// @notice One-command local demo: deploys the whole protocol on Anvil with mock USDC, mock
///         tokenized stocks, settable price feeds and a mock DEX, then launches three sample
///         baskets and makes one sample investment.
///
///           anvil
///           forge script script/DeployLocal.s.sol --rpc-url local --broadcast
///
/// @dev Uses Anvil's well-known development keys. They are public: never send real funds to
///      these accounts. Addresses are written to deployments/31337.json for the web app.
contract DeployLocal is Script {
    // Anvil default accounts #0 to #3.
    uint256 constant DEPLOYER_KEY = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;
    uint256 constant CREATOR_KEY = 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d;
    uint256 constant ALICE_KEY = 0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a;
    uint256 constant BOB_KEY = 0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6;

    struct Stock {
        string symbol;
        string name;
        int256 price; // USD, 8 decimals
        address token;
        address feed;
    }

    Stock[] stocks;
    MockERC20 usdc;
    OracleRegistry oracle;
    MockDex dex;
    BasketFactory factory;

    function run() external {
        address deployer = vm.addr(DEPLOYER_KEY);
        address creator = vm.addr(CREATOR_KEY);
        address alice = vm.addr(ALICE_KEY);
        address bob = vm.addr(BOB_KEY);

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

        vm.startBroadcast(DEPLOYER_KEY);
        usdc = new MockERC20("USD Coin (mock)", "USDC", 6);
        // Feeds on a local chain only update when someone pokes them, so allow a long staleness window.
        oracle = new OracleRegistry(deployer, address(usdc), 30 days);
        for (uint256 i; i < stocks.length; ++i) {
            Stock storage s = stocks[i];
            s.token = address(new MockERC20(s.name, s.symbol, 8));
            s.feed = address(new MockAggregator(string.concat("Mock ", s.symbol), s.price));
            oracle.setFeed(s.token, s.feed);
        }
        dex = new MockDex(address(oracle), 30); // 0.30% per swap
        // Protocol keeps 10% of performance fees; rebalances within 1% of oracle; 60s cooldown for demos.
        factory = new BasketFactory(deployer, address(oracle), address(dex), deployer, 1_000, 100, 60);

        usdc.mint(deployer, 100_000e6);
        usdc.mint(creator, 100_000e6);
        usdc.mint(alice, 100_000e6);
        usdc.mint(bob, 100_000e6);
        vm.stopBroadcast();

        vm.startBroadcast(CREATOR_KEY);
        address aiBasket = _create(
            "AI Compute Leaders",
            "AICOMP",
            "The companies selling the picks and shovels of the AI build-out: chips, cloud and models.",
            _tokens3("NVDAc", "MSFTc", "GOOGLc"),
            _weights3(4_000, 3_000, 3_000),
            1_000
        );
        _create(
            "High Beta Frontier",
            "FRONTIER",
            "Concentrated, volatile bets on electrification, space and bitcoin treasuries.",
            _tokens3("TSLAc", "SPCXc", "MSTRc"),
            _weights3(4_000, 3_500, 2_500),
            1_500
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
            500
        );
        vm.stopBroadcast();

        // Alice makes the first investment so the app has something to show.
        vm.startBroadcast(ALICE_KEY);
        usdc.approve(aiBasket, type(uint256).max);
        BasketVault(aiBasket).deposit(25e18, 2_600e6, alice, new bytes[](0));
        vm.stopBroadcast();

        _writeDeployment();
        console2.log("factory", address(factory));
        console2.log("baskets", factory.basketCount());
    }

    function _create(
        string memory name,
        string memory symbol,
        string memory description,
        address[] memory tokens,
        uint256[] memory weights,
        uint16 feeBps
    ) private returns (address) {
        return factory.createBasket(name, symbol, description, tokens, weights, feeBps);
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

    function _weights3(uint256 a, uint256 b, uint256 c) private pure returns (uint256[] memory w) {
        w = new uint256[](3);
        w[0] = a;
        w[1] = b;
        w[2] = c;
    }

    function _writeDeployment() private {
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
            '{\n  "chainId": 31337,\n  "local": true,\n  "deployBlock": 0,\n  "factory": "',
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
        vm.writeFile("deployments/31337.json", json);
    }
}
