// SPDX-License-Identifier: MIT
pragma solidity 0.8.19;

import "forge-std/Test.sol";
import "../contracts/TokenLocker.sol";
import "./mock/MockERC20.sol";

/**
 * @title TokenLockerTest
 * @dev Test suite for TokenLocker contract
 */
contract TokenLockerTest is Test {
    TokenLocker public tokenLocker;
    MockERC20 public mockToken;
    
    // ETH address constant for testing
    address constant ETH_ADDRESS = 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE;
    
    address public user1 = address(0x2);
    address public user2 = address(0x3);
    
    uint256 public constant INITIAL_SUPPLY = 1000000 * 10**18;
    uint256 public constant LOCK_AMOUNT = 100 * 10**18;
    uint256 public constant LOCK_TIME = 7 days;
    uint256 public constant MAX_LOCK_DURATION = 365 days;

    bytes32 public constant TEST_KEY = keccak256("test-activity");

    event TokensLocked(
        bytes32 indexed key,
        address indexed user,
        address indexed token,
        uint128 amount,
        uint64 lockTime
    );
    
    event TokensUnlocked(
        bytes32 indexed key,
        address indexed user,
        address indexed token,
        uint128 amount
    );

    function setUp() public {
        // Deploy contracts
        tokenLocker = new TokenLocker();
        
        mockToken = new MockERC20("Test Token", "TT", INITIAL_SUPPLY);
        
        // Distribute tokens
        mockToken.transfer(user1, 1000 * 10**18);
        mockToken.transfer(user2, 1000 * 10**18);
        
        // Approve tokens
        vm.prank(user1);
        mockToken.approve(address(tokenLocker), type(uint256).max);
        
        vm.prank(user2);
        mockToken.approve(address(tokenLocker), type(uint256).max);
    }

    function testLock() public {
        vm.prank(user1);
        tokenLocker.lock(TEST_KEY, address(mockToken), uint128(LOCK_AMOUNT), uint64(LOCK_TIME));
        
        // Verify lock was created
        (uint256 amount, uint256 lockTime, uint256 startTime, bool isLocked) = 
            tokenLocker.getLockInfo(TEST_KEY, user1, address(mockToken));
        
        assertEq(amount, LOCK_AMOUNT);
        assertEq(lockTime, LOCK_TIME);
        assertEq(startTime, block.timestamp);
        assertTrue(isLocked);
        
        // Verify user balance decreased
        assertEq(mockToken.balanceOf(user1), 900 * 10**18);
        assertEq(mockToken.balanceOf(address(tokenLocker)), LOCK_AMOUNT);
    }

    function testLockInvalidInputs() public {
        // Test zero token address without sending ETH
        vm.prank(user1);
        vm.expectRevert(TokenLocker.MsgValueMismatch.selector);
        tokenLocker.lock(TEST_KEY, ETH_ADDRESS, uint128(LOCK_AMOUNT), uint64(LOCK_TIME));
        
        // Test zero amount
        vm.prank(user1);
        vm.expectRevert(TokenLocker.InvalidAmount.selector);
        tokenLocker.lock(TEST_KEY, address(mockToken), uint128(0), uint64(LOCK_TIME));
        
        // Test zero lock time
        vm.prank(user1);
        vm.expectRevert(TokenLocker.InvalidLockTime.selector);
        tokenLocker.lock(TEST_KEY, address(mockToken), uint128(LOCK_AMOUNT), uint64(0));
        
        // Test invalid lock time (too long)
        vm.prank(user1);
        vm.expectRevert(TokenLocker.InvalidLockTime.selector);
        tokenLocker.lock(TEST_KEY, address(mockToken), uint128(LOCK_AMOUNT), uint64(MAX_LOCK_DURATION + 1));
    }


    function testLockDuplicate() public {
        // First lock
        vm.prank(user1);
        tokenLocker.lock(TEST_KEY, address(mockToken), uint128(LOCK_AMOUNT), uint64(LOCK_TIME));
        
        // Try to lock again with same key and token
        vm.prank(user1);
        vm.expectRevert(TokenLocker.AlreadyLocked.selector);
        tokenLocker.lock(TEST_KEY, address(mockToken), uint128(LOCK_AMOUNT), uint64(LOCK_TIME));
    }

    function testUnlock() public {
        // Create lock
        vm.prank(user1);
        tokenLocker.lock(TEST_KEY, address(mockToken), uint128(LOCK_AMOUNT), uint64(LOCK_TIME));
        
        // Fast forward time
        vm.warp(block.timestamp + LOCK_TIME + 1);
        
        // Unlock tokens
        vm.prank(user1);
        tokenLocker.unlock(TEST_KEY, address(mockToken));
        
        // Verify tokens returned
        assertEq(mockToken.balanceOf(user1), 1000 * 10**18);
        assertEq(mockToken.balanceOf(address(tokenLocker)), 0);
        
        // Verify lock is removed
        (uint256 amount, , , ) = tokenLocker.getLockInfo(TEST_KEY, user1, address(mockToken));
        assertEq(amount, 0);
    }

    function testUnlockNotExpired() public {
        // Create lock
        vm.prank(user1);
        tokenLocker.lock(TEST_KEY, address(mockToken), uint128(LOCK_AMOUNT), uint64(LOCK_TIME));
        
        // Try to unlock before expiration
        vm.prank(user1);
        vm.expectRevert(TokenLocker.LockNotExpired.selector);
        tokenLocker.unlock(TEST_KEY, address(mockToken));
    }

    function testUnlockNotFound() public {
        // Try to unlock non-existent lock
        vm.prank(user1);
        vm.expectRevert(TokenLocker.LockNotFound.selector);
        tokenLocker.unlock(TEST_KEY, address(mockToken));
    }


    function testMultipleUsers() public {
        bytes32 key1 = keccak256("activity1");
        bytes32 key2 = keccak256("activity2");
        
        // User1 locks
        vm.prank(user1);
        tokenLocker.lock(key1, address(mockToken), uint128(LOCK_AMOUNT), uint64(LOCK_TIME));
        
        // User2 can lock with same key and token
        vm.prank(user2);
        tokenLocker.lock(key1, address(mockToken), uint128(LOCK_AMOUNT), uint64(LOCK_TIME));
        
        // User1 can lock with different key
        vm.prank(user1);
        tokenLocker.lock(key2, address(mockToken), uint128(LOCK_AMOUNT), uint64(LOCK_TIME));
        
        // Verify all locks exist
        (uint256 amount1, , , ) = tokenLocker.getLockInfo(key1, user1, address(mockToken));
        (uint256 amount2, , , ) = tokenLocker.getLockInfo(key1, user2, address(mockToken));
        (uint256 amount3, , , ) = tokenLocker.getLockInfo(key2, user1, address(mockToken));
        
        assertEq(amount1, LOCK_AMOUNT);
        assertEq(amount2, LOCK_AMOUNT);
        assertEq(amount3, LOCK_AMOUNT);
    }

    function testEvents() public {
        // Test lock event
        vm.expectEmit(true, true, true, true);
        emit TokensLocked(TEST_KEY, user1, address(mockToken), uint128(LOCK_AMOUNT), uint64(LOCK_TIME));
        
        vm.prank(user1);
        tokenLocker.lock(TEST_KEY, address(mockToken), uint128(LOCK_AMOUNT), uint64(LOCK_TIME));
        
        // Fast forward time
        vm.warp(block.timestamp + LOCK_TIME + 1);
        
        // Test unlock event
        vm.expectEmit(true, true, true, true);
        emit TokensUnlocked(TEST_KEY, user1, address(mockToken), uint128(LOCK_AMOUNT));
        
        vm.prank(user1);
        tokenLocker.unlock(TEST_KEY, address(mockToken));
    }

    function testNativeLock() public {
        uint256 ethAmount = 1 ether;
        
        // Lock native ETH
        vm.deal(user1, ethAmount);
        vm.prank(user1);
        tokenLocker.lock{value: ethAmount}(TEST_KEY, ETH_ADDRESS, uint128(ethAmount), uint64(LOCK_TIME));
        
        // Verify lock was created
        (uint256 amount, uint256 lockTime, uint256 startTime, bool isLocked) = 
            tokenLocker.getLockInfo(TEST_KEY, user1, ETH_ADDRESS);
        
        assertEq(amount, ethAmount);
        assertEq(lockTime, LOCK_TIME);
        assertEq(startTime, block.timestamp);
        assertTrue(isLocked);
        
        // Verify contract balance
        assertEq(address(tokenLocker).balance, ethAmount);
    }

    function testNativeUnlock() public {
        uint256 ethAmount = 1 ether;
        
        // Lock native ETH
        vm.deal(user1, ethAmount);
        vm.prank(user1);
        tokenLocker.lock{value: ethAmount}(TEST_KEY, ETH_ADDRESS, uint128(ethAmount), uint64(LOCK_TIME));
        
        // Fast forward time
        vm.warp(block.timestamp + LOCK_TIME + 1);
        
        uint256 initialBalance = user1.balance;
        
        // Unlock native ETH
        vm.prank(user1);
        tokenLocker.unlock(TEST_KEY, ETH_ADDRESS);
        
        // Verify ETH returned
        assertEq(user1.balance, initialBalance + ethAmount);
        assertEq(address(tokenLocker).balance, 0);
        
        // Verify lock is removed
        (uint256 amount, , , ) = tokenLocker.getLockInfo(TEST_KEY, user1, ETH_ADDRESS);
        assertEq(amount, 0);
    }

    function testNativeLockInvalidInputs() public {
        uint256 ethAmount = 1 ether;
        vm.deal(user1, ethAmount);
        
        // Test zero amount
        vm.prank(user1);
        vm.expectRevert(TokenLocker.InvalidAmount.selector);
        tokenLocker.lock{value: 0}(TEST_KEY, ETH_ADDRESS, uint128(0), uint64(LOCK_TIME));
        
        // Test msg.value mismatch
        vm.prank(user1);
        vm.expectRevert(TokenLocker.MsgValueMismatch.selector);
        tokenLocker.lock{value: ethAmount}(TEST_KEY, ETH_ADDRESS, uint128(ethAmount / 2), uint64(LOCK_TIME));
        
        // Test sending ETH for ERC20 token
        vm.prank(user1);
        vm.expectRevert(TokenLocker.MsgValueMismatch.selector);
        tokenLocker.lock{value: ethAmount}(TEST_KEY, address(mockToken), uint128(LOCK_AMOUNT), uint64(LOCK_TIME));
    }

    function testNativeLockDuplicate() public {
        uint256 ethAmount = 1 ether;
        vm.deal(user1, ethAmount);
        
        // First lock
        vm.prank(user1);
        tokenLocker.lock{value: ethAmount}(TEST_KEY, ETH_ADDRESS, uint128(ethAmount), uint64(LOCK_TIME));
        
        // Try to lock again with same key
        vm.deal(user1, ethAmount);
        vm.prank(user1);
        vm.expectRevert(TokenLocker.AlreadyLocked.selector);
        tokenLocker.lock{value: ethAmount}(TEST_KEY, ETH_ADDRESS, uint128(ethAmount), uint64(LOCK_TIME));
    }

    function testNativeUnlockNotExpired() public {
        uint256 ethAmount = 1 ether;
        vm.deal(user1, ethAmount);
        
        // Lock native ETH
        vm.prank(user1);
        tokenLocker.lock{value: ethAmount}(TEST_KEY, ETH_ADDRESS, uint128(ethAmount), uint64(LOCK_TIME));
        
        // Try to unlock before expiration
        vm.prank(user1);
        vm.expectRevert(TokenLocker.LockNotExpired.selector);
        tokenLocker.unlock(TEST_KEY, ETH_ADDRESS);
    }

    function testNativeEvents() public {
        uint256 ethAmount = 1 ether;
        vm.deal(user1, ethAmount);
        
        // Test lock event
        vm.expectEmit(true, true, true, true);
        emit TokensLocked(TEST_KEY, user1, ETH_ADDRESS, uint128(ethAmount), uint64(LOCK_TIME));
        
        vm.prank(user1);
        tokenLocker.lock{value: ethAmount}(TEST_KEY, ETH_ADDRESS, uint128(ethAmount), uint64(LOCK_TIME));
        
        // Fast forward time
        vm.warp(block.timestamp + LOCK_TIME + 1);
        
        // Test unlock event
        vm.expectEmit(true, true, true, true);
        emit TokensUnlocked(TEST_KEY, user1, ETH_ADDRESS, uint128(ethAmount));
        
        vm.prank(user1);
        tokenLocker.unlock(TEST_KEY, ETH_ADDRESS);
    }

}