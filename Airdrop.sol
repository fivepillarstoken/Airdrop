// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/**
 * @title Vesting
 * @dev Linear token vesting contract with a fixed 12-year duration per schedule
 * @notice Callers deposit `fivePT` tokens on behalf of beneficiaries; tokens vest linearly and are released over time
 * @author Scarch Team
 */
contract Vesting {
    using SafeERC20 for IERC20;

    /// @notice Error thrown when zero address is provided
    error ZeroAddress();

    /// @notice Error thrown when zero amount is provided
    error ZeroAmount();

    /// @notice Error thrown when the array lengths are not equal
    error InvalidArrayLength();

    /**
     * @dev Struct containing vesting information for each beneficiary
     * @param start The timestamp when vesting starts
     * @param released The amount of tokens already released
     * @param vestedAmount The total amount of tokens in the vesting schedule
     */
    struct VestingInfo {
        uint256 start;
        uint256 released;
        uint256 vestedAmount;
    }

    /// @notice Mapping of beneficiary addresses to their vesting information
    mapping(address => VestingInfo) public vestingInfo;
    
    /// @notice The 5PT token that gets released to beneficiaries
    IERC20 public immutable fivePT;

    /// @notice Total outstanding amount of tokens across all active vesting schedules
    uint256 public totalVestedAmount;

    /// @notice Vesting duration constant: 12 years (4380 days, expressed in seconds)
    uint256 private constant _duration = 4380 days; // 12 years

    /// @notice Emitted when a new vesting schedule is deposited
    /// @param beneficiary The address of the beneficiary
    /// @param amount The amount of tokens being vested
    /// @param start The timestamp when vesting starts
    event VestingDeposited(address beneficiary, uint256 amount, uint256 start);
    
    /// @notice Emitted when tokens are released to a beneficiary
    /// @param beneficiary The address of the beneficiary
    /// @param amount The amount of tokens released
    event VestingReleased(address beneficiary, uint256 amount);

    /**
     * @dev Initializes the Vesting contract
     * @param _fivePT The ERC20 token that will be vested and released to beneficiaries
     * @notice The token address must be non-zero
     */
    constructor(IERC20 _fivePT) {
        if (address(_fivePT) == address(0)) revert ZeroAddress();
        fivePT = _fivePT;
    }

    /**
     * @notice Creates or tops up a vesting schedule for a single beneficiary
     * @dev Transfers `amount` of `fivePT` tokens from the caller to this contract
     * @param beneficiary The beneficiary that will receive vested tokens
     * @param amount The amount of tokens to allocate to the beneficiary
     */
    function depositVesting(address beneficiary, uint256 amount) external virtual {
        _depositVesting(beneficiary, amount);
        fivePT.safeTransferFrom(msg.sender, address(this), amount);
    }

    /**
     * @notice Creates or tops up multiple vesting schedules in a single transaction
     * @dev Transfers the total `amounts` sum of `fivePT` tokens from the caller to this contract
     * @param beneficiaries The list of beneficiaries to receive a vesting allocation
     * @param amounts The list of token amounts allocated per beneficiary
     */
    function depositVestingBatch(
        address[] calldata beneficiaries,
        uint256[] calldata amounts
    ) external virtual {
        if (beneficiaries.length != amounts.length) revert InvalidArrayLength();
        uint256 totalAmount = 0;
        for (uint256 i = 0; i < beneficiaries.length; i++) {
            totalAmount += amounts[i];
            _depositVesting(beneficiaries[i], amounts[i]);
        }
        fivePT.safeTransferFrom(msg.sender, address(this), totalAmount);
    }

    /**
     * @dev Getter for the vesting duration
     * @return The vesting duration in seconds (4380 days)
     */
    function duration() public pure returns (uint256) {
        return _duration;
    }

    /**
     * @dev Getter for the start timestamp of a beneficiary's vesting
     * @param beneficiary The address of the beneficiary
     * @return The timestamp when vesting starts for the beneficiary
     */
    function start(address beneficiary) public view virtual returns (uint256) {
        return vestingInfo[beneficiary].start;
    }

    /**
     * @dev Getter for the end timestamp of a beneficiary's vesting
     * @param beneficiary The address of the beneficiary
     * @return The timestamp when vesting ends for the beneficiary
     */
    function end(address beneficiary) public view virtual returns (uint256) {
        return start(beneficiary) + duration();
    }

    /**
     * @dev Amount of vested tokens already released to beneficiary
     * @param beneficiary The address of the beneficiary
     * @return The amount of tokens already released
     */
    function released(address beneficiary) public view virtual returns (uint256) {
        return vestingInfo[beneficiary].released;
    }

    /**
     * @dev Getter for the amount of releasable tokens for beneficiary
     * @param beneficiary The address of the beneficiary
     * @return The amount of tokens that can be released right now
     */
    function releasable(address beneficiary) public view virtual returns (uint256) {
        return vestedAmount(beneficiary, uint64(block.timestamp)) - released(beneficiary);
    }

    /**
     * @dev Releases vested tokens to the caller
     * @notice Emits a {VestingReleased} event
     */
    function release() public virtual {
        address beneficiary = msg.sender;
        uint256 amount = releasable(beneficiary);
        vestingInfo[beneficiary].released += amount;
        totalVestedAmount -= amount;
        emit VestingReleased(beneficiary, amount);
        fivePT.safeTransfer(beneficiary, amount);
    }

    /**
     * @dev Calculates the amount of tokens that has already vested for beneficiary at a specific timestamp
     * @param beneficiary The address of the beneficiary
     * @param timestamp The timestamp to calculate vested amount for
     * @return The amount of tokens that have vested by the given timestamp
     * @notice Minor precision loss due to integer division is expected and acceptable (max ~0.02% over 12 years)
     */
    function vestedAmount(address beneficiary, uint64 timestamp) public view virtual returns (uint256) {
        return _vestingSchedule(
            vestingInfo[beneficiary].vestedAmount,
            timestamp,
            start(beneficiary),
            end(beneficiary)
        );
    }

    /**
     * @dev Internal helper that records vesting information for a beneficiary
     * @notice For beneficiaries with an existing vesting schedule, the new allocation is added to the previous amount while keeping the original start timestamp
     * @param beneficiary The address receiving the vesting allocation
     * @param amount The amount of tokens to allocate
     */
    function _depositVesting(address beneficiary, uint256 amount) internal {
        if (amount == 0) revert ZeroAmount();
        if (beneficiary == address(0)) revert ZeroAddress();

        totalVestedAmount += amount;
        if (vestingInfo[beneficiary].vestedAmount > 0) {
            vestingInfo[beneficiary].vestedAmount += amount;
        } else {
            vestingInfo[beneficiary] = VestingInfo({
                start: block.timestamp,
                released: 0,
                vestedAmount: amount
            });
        }

        emit VestingDeposited(beneficiary, amount, block.timestamp);
    }

    /**
     * @dev Virtual implementation of the vesting formula
     * @param totalAllocation The total amount of tokens allocated for vesting
     * @param timestamp The timestamp to calculate vested amount for
     * @param startTimestamp The timestamp when vesting starts
     * @param endTimestamp The timestamp when vesting ends
     * @return The amount of tokens that have vested by the given timestamp
     * @notice Tokens vest linearly between the start and end timestamps
     * @notice Integer division results in minimal precision loss that is considered acceptable
     */
    function _vestingSchedule(
        uint256 totalAllocation,
        uint64 timestamp,
        uint256 startTimestamp,
        uint256 endTimestamp
    ) internal view virtual returns (uint256) {
        if (timestamp < startTimestamp) {
            return 0;
        } else if (timestamp >= endTimestamp) {
            return totalAllocation;
        } else {            
            // Release tokens proportionally to complete days passed
            return (totalAllocation * (timestamp - startTimestamp)) / duration();
        }
    }
}
