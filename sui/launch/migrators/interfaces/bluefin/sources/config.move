/// Bluefin Spot v17 link interface. Never execute these stubs.
module bluefin_spot::config;

public struct GlobalConfig has store, key { id: UID }

public fun get_tick_range(
    _arg0: &bluefin_spot::config::GlobalConfig,
): (integer_mate::i32::I32, integer_mate::i32::I32) { abort 0 }
