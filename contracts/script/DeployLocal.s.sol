// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockDeployment} from "./MockDeployment.sol";

/// @title DeployLocal
/// @notice One-command local demo: deploys the whole protocol on Anvil with mock USDC, mock
///         tokenized stocks, settable price feeds and a mock DEX, then launches three sample
///         baskets and makes one sample investment.
///
///           anvil --port 8546
///           forge script script/DeployLocal.s.sol --rpc-url local --broadcast
///
/// @dev Uses Anvil's well-known development keys. They are public: never send real funds to
///      these accounts. Addresses are written to deployments/31337.json for the web app.
contract DeployLocal is MockDeployment {
    // Anvil default accounts #0 to #3.
    uint256 constant DEPLOYER_KEY = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;
    uint256 constant CREATOR_KEY = 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d;
    uint256 constant ALICE_KEY = 0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a;
    uint256 constant BOB_KEY = 0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6;
    // Anvil accounts #4 and #5: the fictional influencers behind the two sample creator coins.
    uint256 constant LILY_KING_KEY = 0x47e179ec197488593b187f80a00eb0da91f1b9d0b13f8733639f19c30a34926a;
    uint256 constant REAL_BULL_KEY = 0x8b3a350cf5c34c9194ca85829a2df0ec3153be0318b5e2d3348e872092edffba;

    function run() external {
        address[] memory funded = new address[](6);
        funded[0] = vm.addr(DEPLOYER_KEY);
        funded[1] = vm.addr(CREATOR_KEY);
        funded[2] = vm.addr(ALICE_KEY);
        funded[3] = vm.addr(BOB_KEY);
        funded[4] = vm.addr(LILY_KING_KEY);
        funded[5] = vm.addr(REAL_BULL_KEY);
        // Alice makes the first investment.
        _deployMocks(Accounts(DEPLOYER_KEY, CREATOR_KEY, ALICE_KEY, funded, LILY_KING_KEY, REAL_BULL_KEY), 30 days);
        _writeDeployment(true);
    }
}
