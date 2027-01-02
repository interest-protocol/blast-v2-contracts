// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[allow(unused_const)]
module blast_sui::errors;

// === Errors ===

#[test_only]
/// An operation requires a positive atomic coin amount.
const EZeroAmount: u64 = 0;

#[test_only]
/// The number of shares exceeds the live blastSUI supply.
const EInvalidShareAmount: u64 = 1;

#[test_only]
/// A positive SUI deposit rounded down to zero blastSUI shares.
const EZeroBlastShares: u64 = 2;

#[test_only]
/// A positive blastSUI redemption rounded down to zero SUI.
const EZeroSuiRedemption: u64 = 3;

#[test_only]
/// The pool is unlisted or a deposit targets a confirmed departure.
const EValidatorNotAccepted: u64 = 4;

#[test_only]
/// A staking pool's validator is not in the active validator set.
const EValidatorNotActive: u64 = 5;

#[test_only]
/// A treasury cap entering vault custody already has supply.
const ENonzeroInitialSupply: u64 = 6;

#[test_only]
/// The output is below the caller's minimum.
const ESlippageExceeded: u64 = 7;

#[test_only]
/// Liquid SUI and every native position together cannot cover the requested amount.
const EInsufficientNativeRedemption: u64 = 8;

#[test_only]
/// blastSUI shares exist but blast custody holds no assets to price them.
const EBlastAssetsDepleted: u64 = 9;

#[test_only]
/// The protocol bootstrap deposit is below the native one-SUI stake minimum.
const EBootstrapBelowNativeMinimum: u64 = 10;

#[test_only]
/// The requested redemption fee exceeds the immutable maximum.
const ERedeemFeeAboveMaximum: u64 = 11;

#[test_only]
/// Fun custody's conservative assets fell below the funSUI supply.
const EFunBackingBelowSupply: u64 = 12;

#[test_only]
/// A required rate or pending reward remains unsettled.
const EStaleExchangeRate: u64 = 13;

#[test_only]
/// A blastSUI deposit is below the native one-SUI staking minimum.
const EBlastDepositBelowNativeMinimum: u64 = 14;

#[test_only]
/// A blastSUI deposit receipt has not reached its native activation epoch.
const EBlastDepositNotActive: u64 = 15;

#[test_only]
/// A blastSUI deposit receipt belongs to another vault.
const EWrongReceiptVault: u64 = 16;

#[test_only]
/// The blastSUI redemption fee consumed the complete atomic payout.
const EZeroSuiAfterFee: u64 = 17;

#[test_only]
/// Native delegation returned stake from a pool other than the one picked.
const EWrongDelegationPool: u64 = 18;

#[test_only]
/// A change still to come could wait a zero delay, so deposits cannot be released.
const EUnguardedDelay: u64 = 19;

#[test_only]
/// Admitted and pending validators already fill the hard cap.
const EMaxValidatorsReached: u64 = 20;

#[test_only]
/// Permissionless withdrawal or retirement requires a departed validator.
const EValidatorStillActive: u64 = 21;

#[test_only]
const EIncompatibleUpgradePolicy: u64 = 22;

#[test_only]
/// The instant fee, per-epoch limit, reward multiplier or lookback is outside its bounds.
const EInvalidInstantTerms: u64 = 23;

#[test_only]
/// A wallet text or URL is empty.
const EEmptyMetadataField: u64 = 24;

#[test_only]
/// A wallet field requires a web URL or, for images only, a Base64 image data URL.
const EInvalidMetadataUrl: u64 = 25;

#[test_only]
/// Instant deposits this epoch would exceed their share of earlier blast backing.
const EInstantDepositLimitExceeded: u64 = 26;

#[test_only]
/// The reward history is not recorded through this epoch, or no pool shows two recent rates.
const EMissingRewardHistory: u64 = 27;

#[test_only]
/// The estimated next reward posting is too large to price an instant deposit.
const EPostingEstimateTooLarge: u64 = 28;

#[test_only]
/// The next redemption-fee or validator delay is shorter than the immutable minimum.
const EDelayBelowMinimum: u64 = 29;

#[test_only]
/// A partial recovery takes less than half of a position that is worth more than 0.001 SUI.
const EPartialWithdrawalTooSmall: u64 = 30;

#[test_only]
/// The largest reward growth of the lookback was recorded at its cap, so its real size is unknown.
const ERewardGrowthCapped: u64 = 31;

macro public(package) fun zero_amount(): u64 { 0 }

macro public(package) fun invalid_share_amount(): u64 { 1 }

macro public(package) fun zero_blast_shares(): u64 { 2 }

macro public(package) fun zero_sui_redemption(): u64 { 3 }

macro public(package) fun validator_not_accepted(): u64 { 4 }

macro public(package) fun validator_not_active(): u64 { 5 }

macro public(package) fun nonzero_initial_supply(): u64 { 6 }

macro public(package) fun slippage_exceeded(): u64 { 7 }

macro public(package) fun insufficient_native_redemption(): u64 { 8 }

macro public(package) fun blast_assets_depleted(): u64 { 9 }

macro public(package) fun bootstrap_below_native_minimum(): u64 { 10 }

macro public(package) fun redeem_fee_above_maximum(): u64 { 11 }

macro public(package) fun fun_backing_below_supply(): u64 { 12 }

macro public(package) fun stale_exchange_rate(): u64 { 13 }

macro public(package) fun blast_deposit_below_native_minimum(): u64 { 14 }

macro public(package) fun blast_deposit_not_active(): u64 { 15 }

macro public(package) fun wrong_receipt_vault(): u64 { 16 }

macro public(package) fun zero_sui_after_fee(): u64 { 17 }

macro public(package) fun wrong_delegation_pool(): u64 { 18 }

macro public(package) fun unguarded_delay(): u64 { 19 }

macro public(package) fun max_validators_reached(): u64 { 20 }

macro public(package) fun validator_still_active(): u64 { 21 }

macro public(package) fun incompatible_upgrade_policy(): u64 { 22 }

macro public(package) fun invalid_instant_terms(): u64 { 23 }

macro public(package) fun empty_metadata_field(): u64 { 24 }

macro public(package) fun invalid_metadata_url(): u64 { 25 }

macro public(package) fun instant_deposit_limit_exceeded(): u64 { 26 }

macro public(package) fun missing_reward_history(): u64 { 27 }

macro public(package) fun posting_estimate_too_large(): u64 { 28 }

macro public(package) fun delay_below_minimum(): u64 { 29 }

macro public(package) fun partial_withdrawal_too_small(): u64 { 30 }

macro public(package) fun reward_growth_capped(): u64 { 31 }
