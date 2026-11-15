// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {VmSafe} from "forge-std/Vm.sol";
import {BasketFactory} from "../src/BasketFactory.sol";
import {OracleRegistry} from "../src/OracleRegistry.sol";
import {SlipstreamAdapter} from "../src/adapters/SlipstreamAdapter.sol";

/// @title DeployBase
/// @notice Deploys the protocol against the real Coinbase tokenized stocks and Chainlink feeds
///         listed in config/base-mainnet.json.
///
///           PRIVATE_KEY=0x... OWNER=0x... TREASURY=0x... \
///           forge script script/DeployBase.s.sol --rpc-url base --broadcast --verify
///
/// @dev READ docs/DEPLOYMENT.md FIRST. Every stock in the config carries the tick spacing of
///      its USDC pool in Aerodrome Slipstream, and this script registers that route. Check the
///      pools are still the deep ones before deploying (liquidity moves), and dry-run the whole
///      flow first with `npm run simulate:base` in ./web.
///
///      The deployer key only pays for deployment and holds ownership of the registry and the
///      adapter just long enough to configure them. Ownership of all three contracts goes to
///      OWNER (use a multisig), who must then call `acceptOwnership()` on the registry and the
///      adapter.
contract DeployBase is Script {
    // Field order must be alphabetical for vm.parseJson to decode into the struct.
    struct Stock {
        address feed;
        string name;
        address pool;
        string symbol;
        int24 tickSpacing;
        address token;
    }

    function run() external {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);
        address owner = vm.envAddress("OWNER");
        address treasury = vm.envAddress("TREASURY");

        string memory cfg = vm.readFile("config/base-mainnet.json");
        require(block.chainid == vm.parseJsonUint(cfg, ".chainId"), "wrong chain");
        address usdc = vm.parseJsonAddress(cfg, ".usdc");
        address router = vm.parseJsonAddress(cfg, ".slipstreamRouter");
        Stock[] memory stocks = abi.decode(vm.parseJson(cfg, ".stocks"), (Stock[]));

        vm.startBroadcast(deployerKey);

        // The deployer owns the registry just long enough to register the feeds.
        OracleRegistry oracle =
            new OracleRegistry(deployer, usdc, uint32(vm.parseJsonUint(cfg, ".maxStalenessSeconds")));
        for (uint256 i; i < stocks.length; ++i) {
            oracle.setFeed(stocks[i].token, stocks[i].feed);
        }
        oracle.transferOwnership(owner); // two-step: OWNER must call acceptOwnership()

        SlipstreamAdapter adapter = new SlipstreamAdapter(deployer, router, usdc);
        for (uint256 i; i < stocks.length; ++i) {
            adapter.setTickSpacing(stocks[i].token, usdc, stocks[i].tickSpacing);
        }
        adapter.transferOwnership(owner); // two-step, as above

        BasketFactory factory = new BasketFactory(
            owner,
            address(oracle),
            address(adapter),
            treasury,
            uint16(vm.parseJsonUint(cfg, ".protocolFeeShareBps")),
            uint16(vm.parseJsonUint(cfg, ".rebalanceSlippageBps")),
            uint32(vm.parseJsonUint(cfg, ".rebalanceCooldownSeconds"))
        );
        vm.stopBroadcast();

        string memory list;
        for (uint256 i; i < stocks.length; ++i) {
            list = string.concat(
                list,
                i == 0 ? "" : ",",
                '\n    {"symbol":"',
                stocks[i].symbol,
                '","name":"',
                stocks[i].name,
                '","token":"',
                vm.toString(stocks[i].token),
                '","feed":"',
                vm.toString(stocks[i].feed),
                '"}'
            );
        }
        string memory json = string.concat(
            '{\n  "chainId": ',
            vm.toString(block.chainid),
            ',\n  "local": false,\n  "deployBlock": ',
            vm.toString(block.number),
            ',\n  "factory": "',
            vm.toString(address(factory)),
            '",\n  "oracle": "',
            vm.toString(address(oracle)),
            '",\n  "swapAdapter": "',
            vm.toString(address(adapter)),
            '",\n  "usdc": "',
            vm.toString(usdc),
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

        console2.log("oracle  ", address(oracle));
        console2.log("adapter ", address(adapter));
        console2.log("factory ", address(factory));
        console2.log("NEXT: OWNER must call acceptOwnership() on the oracle and on the adapter.");
    }
}
