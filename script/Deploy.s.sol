// SPDX-License-Identifier: MIT
pragma solidity 0.8.19;

import "forge-std/Script.sol";
import "../contracts/TokenLocker.sol";

/**
 * @title Deploy
 * @dev Deployment script for TokenLocker contract
 */
contract Deploy is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);
        
        console.log("Deploying contracts with account:", deployer);
        console.log("Account balance:", deployer.balance);

        vm.startBroadcast(deployerPrivateKey);
        
        TokenLocker tokenLocker = new TokenLocker();
        
        vm.stopBroadcast();
        
        console.log("TokenLocker deployed at:", address(tokenLocker));
    }
}