// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockDeployment} from "./MockDeployment.sol";

/// @title DeployTestnet
/// @notice Deploys the demo to a public testnet (Base Sepolia) with MOCK stocks, MOCK USDC and
///         MOCK price feeds. Coinbase tokenized stocks do not exist on Base Sepolia, so this is
///         the same setup as the local demo, on a network anyone can reach. One key plays every
///         role: deployer, protocol owner, treasury, creator of the sample baskets and creator
///         coins, and the first investor.
///
///           export PRIVATE_KEY=0x...                       # funded with a little Base Sepolia ETH
///           export BASE_SEPOLIA_RPC_URL=https://sepolia.base.org
///           forge script script/DeployTestnet.s.sol --rpc-url base_sepolia            # rehearse
///           forge script script/DeployTestnet.s.sol --rpc-url base_sepolia --broadcast
///
///         Writes deployments/<chainId>.json (84532 for Base Sepolia) when run with --broadcast.
/// @dev Everyone can mint the mock tokens and move the mock prices, by design: it is a demo.
contract DeployTestnet is MockDeployment {
    function run() external {
        require(block.chainid != 8453, "DeployTestnet: refusing to deploy mocks to Base mainnet");
        uint256 key = vm.envUint("PRIVATE_KEY");
        address[] memory funded = new address[](1);
        funded[0] = vm.addr(key);
        // A year of staleness: nobody is required to poke the mock feeds for the demo to keep working.
        _deployMocks(Accounts(key, key, key, funded, key, key), 365 days);
        _writeDeployment(false);
    }
}
