// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

/// @title ISurplusReceipt
/// @notice The summary a settlement publishes so one epoch's surplus can be
///         attributed without replaying the whole transaction.
///
/// WHY THIS EXISTS
/// A batch auction reports a clearing price. That says nothing about the value the
/// batch created or who received it. Otter keeps the surplus — the difference
/// between what the pool produced and what traders were paid — and routes it to
/// the LPs who were present when the epoch opened. Without a published summary,
/// that attribution is only visible by decoding every event of a settlement.
///
/// WHAT IS AND IS NOT CLAIMED
///   - This is a FEASIBLE settlement, not a canonical one. The surplus figure is
///     what the executed swap produced minus what the outcome paid. The solver
///     chose the outcome; the verifier accepted it. See
///     `OtterSettlement`'s TRUST MODEL note and `docs/SURPLUS_RECEIPT.md`.
///   - The per-LP split is NOT emitted here. It already exists as
///     `OtterRewardLedger.RewardAllocated`, one event per position. Duplicating
///     it would double the gas for information that is already on chain. This
///     event gives the summary and points at that per-LP record.
///   - Nothing here is audited, and this standard is scoped to this
///     implementation. It is a description of what Otter emits, not a claim that
///     it is the correct accounting for every batch design.
///
/// REPRODUCING IT
/// The SUMMARY fields (input, payouts, surplus, caller, LP count) can be
/// recomputed from the settlement's calldata, the opening snapshot and this
/// event. The solver-discretion BAND cannot: it needs the per-order outcome
/// arrays, which are calldata and not repeated here. `solver/src/receipt-cli.ts`
/// produces both from an offline fixture; see `docs/SURPLUS_RECEIPT.md`.
interface ISurplusReceipt {
    /// @param poolId the registered pool this epoch belongs to
    /// @param epoch the batch identifier
    /// @param snapshotHash the commitment recorded when the epoch opened. Binds
    ///        this receipt to the exact price, liquidity and LP roster used.
    /// @param totalIn dominant-side input the verifier accepted
    /// @param paid0 total paid to traders in currency0
    /// @param paid1 total paid to traders in currency1
    /// @param surplus the realised residual routed to opening LPs
    /// @param modelledSurplus `OtterMath`'s prediction, which differs from
    ///        `surplus` by the unused discretisation allowance
    /// @param solver the account that submitted the outcome
    /// @param lpCount opening positions that received weight, or 0 if none
    ///
    /// @dev Payouts are per currency, not summed. The dominant side is paid in the
    ///      token it receives and the minority side in the token it receives — the
    ///      opposite currency — so a single `totalPaid` would have no unit. Two
    ///      fields keep every number denominated in one asset.
    ///
    ///      The per-LP split is NOT emitted here. It already exists as
    ///      `OtterRewardLedger.RewardAllocated`, one event per position, and this
    ///      event's `lpCount` tells a reader how many of those to expect. A
    ///      duplicate event in this interface would be dead weight on chain.
    event SurplusReceipt(
        bytes32 indexed poolId,
        uint256 indexed epoch,
        bytes32 indexed snapshotHash,
        uint256 totalIn,
        uint256 paid0,
        uint256 paid1,
        uint256 surplus,
        uint256 modelledSurplus,
        address solver,
        uint256 lpCount
    );
}
