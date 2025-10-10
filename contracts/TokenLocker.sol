// SPDX-License-Identifier: MIT
pragma solidity 0.8.19;

import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";


/**
 * @title TokenLocker
 * @notice Universal token locking contract supporting native tokens and (most) ERC20 tokens
 * @dev Secure, permissionless locking system organized by activity keys (bytes32).
 *
 * Key Features:
 * - Asset Support: Locks both native tokens (e.g., ETH, BNB, MATIC) and standard ERC20 tokens
 * - Activity Keys: Organize and manage locks with arbitrary bytes32 keys
 * - Flexible Duration: Each lock can be set from 1 second to 1 year
 * - Security: Uses non-reentrancy guard (ReentrancyGuard) and follows CEI (Checks-Effects-Interactions) pattern
 * - Gas Efficient: Each lock record is packed into a single storage slot to minimize gas usage
 *
 * Compatibility Notes:
 * - Supported: Standard ERC20 tokens with stable transfer semantics
 * - Not Supported:
 *   - Fee-on-transfer / tax tokens
 *   - Deflationary or auto-burn tokens
 *   - Rebasing tokens
 *   - Tokens with transfer hooks or callbacks (e.g., ERC-777 style)
 *   - Any “modified” ERC20 whose transfer amount or behavior deviates from the standard
 *
 * Supported Operations:
 * - Lock / unlock native tokens and compatible ERC20 tokens using activity keys
 * - Query lock details and status
 * - Allow multiple concurrent locks per user under different keys
 *
 * Storage Layout:
 * mapping(bytes32 => mapping(address => mapping(address => LockInfo)))
 * key => user => token address (or native token placeholder) => lock info
 */
contract TokenLocker is ReentrancyGuard {
    using SafeERC20 for IERC20;

    // =============================================================================
    // CONSTANTS
    // =============================================================================

    /// @notice Native token identifier address
    address internal constant ETH_ADDRESS = 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE;
    
    /// @notice Zero address for invalid token addresses
    address internal constant ZERO_ADDRESS = address(0);

    /// @notice Zero bytes32 constant for invalid keys
    bytes32 internal constant ZERO_BYTES32 = bytes32(0);

    /// @notice Maximum lock duration (1 year)
    uint64 public constant MAX_LOCK_DURATION = 365 days;

    // =============================================================================
    // STRUCTS
    // =============================================================================

    /// @notice Lock information structure
    /// @dev Optimized storage layout: all fields packed in single storage slot
    /// @dev Layout: [128 bits amount][64 bits lockTime][64 bits startTime] (256 bits total)
    struct LockInfo {
        uint128 amount;         // Amount of tokens locked (128 bits = 2^128-1)
        uint64 lockTime;        // Lock duration in seconds (64 bits = 2^64-1 seconds)
        uint64 startTime;       // Lock start timestamp (64 bits = 2^64-1 seconds, safe until 2106)
    }

    // =============================================================================
    // STORAGE
    // =============================================================================

    /// @notice Lock information mapping: key => user => token => LockInfo
    /// @dev Use ETH_ADDRESS for token to represent native ETH
    mapping(bytes32 => mapping(address => mapping(address => LockInfo))) internal userLocks;

    // =============================================================================
    // EVENTS
    // =============================================================================

    /// @notice Emitted when tokens are locked
    /// @param key The activity key associated with the lock
    /// @param user The address of the user locking tokens
    /// @param token The address of the token being locked
    /// @param amount The amount of tokens locked
    /// @param lockTime The duration of the lock in seconds
    event TokensLocked(
        bytes32 indexed key,
        address indexed user,
        address indexed token,
        uint128 amount,
        uint64 lockTime
    );
    
    /// @notice Emitted when tokens are unlocked
    /// @param key The activity key associated with the unlock
    /// @param user The address of the user unlocking tokens
    /// @param token The address of the token being unlocked (ETH_ADDRESS for native ETH)
    /// @param amount The amount of tokens unlocked
    event TokensUnlocked(
        bytes32 indexed key,
        address indexed user,
        address indexed token,
        uint128 amount
    );

    // =============================================================================
    // ERRORS
    // =============================================================================

    /// @notice Thrown when key is invalid (zero bytes32)
    error InvalidKey();

    /// @notice Thrown when token address is invalid (zero address)
    error InvalidToken();

    /// @notice Thrown when amount is zero
    error InvalidAmount();
    
    /// @notice Thrown when lock time is invalid (zero or exceeds maximum)
    error InvalidLockTime();
    
    /// @notice Thrown when lock is not found
    error LockNotFound();
    
    /// @notice Thrown when attempting to unlock before lock expires
    error LockNotExpired();
    
    /// @notice Thrown when attempting to lock with same key and token combination
    error AlreadyLocked();

    /// @notice Thrown when native ETH transfer fails
    error NativeTransferFailed();
    
    /// @notice Thrown when msg.value doesn't match amount for native ETH
    error MsgValueMismatch();

    // =============================================================================
    // CONSTRUCTOR
    // =============================================================================

    /// @notice Constructor
    constructor() {}

    // =============================================================================
    // EXTERNAL FUNCTIONS
    // =============================================================================

    /**
     * @notice Lock tokens for a specified duration
     * @dev Implements secure pattern: Checks -> Interactions -> Effects
     * @dev Use ETH_ADDRESS for native ETH, ZERO_ADDRESS for invalid token
     * @param key Activity key to identify the lock
     * @param token Address of the ERC20 token to lock (ETH_ADDRESS for native ETH)
     * @param amount Amount of tokens to lock
     * @param lockTime Lock duration in seconds
     */
    function lock(
        bytes32 key,
        address token,
        uint128 amount,
        uint64 lockTime
    ) external payable nonReentrant {
        // Input validation
        if (key == ZERO_BYTES32) revert InvalidKey();
        if (token == ZERO_ADDRESS) revert InvalidToken();
        if (amount == 0) revert InvalidAmount();
        if (lockTime == 0 || lockTime > MAX_LOCK_DURATION) revert InvalidLockTime();
        
        // Check for existing lock
        if (userLocks[key][msg.sender][token].amount > 0) revert AlreadyLocked();

        // Handle token transfer based on token type
        if (token == ETH_ADDRESS) {
            // Native ETH lock
            if (msg.value != amount) revert MsgValueMismatch();
        } else {
            // ERC20 token lock
            if (msg.value != 0) revert MsgValueMismatch();
            IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        }

        // Store lock information with precise timestamp
        userLocks[key][msg.sender][token] = LockInfo({
            amount: amount,
            lockTime: lockTime,
            startTime: uint64(block.timestamp) // Safe until year 2106, no overflow check needed
        });

        emit TokensLocked(key, msg.sender, token, amount, lockTime);
    }

    /**
     * @notice Unlock tokens after lock period expires
     * @param key Activity key to identify the lock
     * @param token Address of the ERC20 token to unlock (ETH_ADDRESS for native ETH)
     */
    function unlock(bytes32 key, address token) external nonReentrant {
        // Input validation
        if (key == ZERO_BYTES32) revert InvalidKey();
        if (token == ZERO_ADDRESS) revert InvalidToken();
        
        LockInfo memory lockInfo = userLocks[key][msg.sender][token];
        
        // Validate lock exists
        if (lockInfo.amount == 0) revert LockNotFound();
        
        // Check lock expiration with precise timestamp comparison
        uint64 currentTime = uint64(block.timestamp);
        uint64 expirationTime = lockInfo.startTime + lockInfo.lockTime;
        if (currentTime < expirationTime) revert LockNotExpired();

        // Update amount to zero in storage
        userLocks[key][msg.sender][token].amount = 0;
        
        // Transfer tokens based on type
        if (token == ETH_ADDRESS) {
            // Native ETH unlock
            (bool success, ) = payable(msg.sender).call{value: lockInfo.amount}("");
            if (!success) revert NativeTransferFailed();
        } else {
            // ERC20 token unlock
            IERC20(token).safeTransfer(msg.sender, lockInfo.amount);
        }

        emit TokensUnlocked(key, msg.sender, token, lockInfo.amount);
    }

    // =============================================================================
    // VIEW FUNCTIONS
    // =============================================================================

    /**
     * @notice Get comprehensive lock information
     * @param key Activity key to identify the lock
     * @param user Address of the user
     * @param token Address of the ERC20 token (ETH_ADDRESS for native ETH)
     * @return amount Amount of tokens locked
     * @return lockTime Lock duration in seconds
     * @return startTime Lock start timestamp
     * @return isLocked Whether the lock is still active
     */
    function getLockInfo(
        bytes32 key,
        address user,
        address token
    ) external view returns (
        uint128 amount,
        uint64 lockTime,
        uint64 startTime,
        bool isLocked
    ) {
        LockInfo memory lockInfo = userLocks[key][user][token];
        amount = lockInfo.amount;
        lockTime = lockInfo.lockTime;
        startTime = lockInfo.startTime;
        
        uint64 currentTime = uint64(block.timestamp);
        uint64 expirationTime = startTime + lockTime;
        isLocked = amount > 0 && currentTime < expirationTime;
    }

}