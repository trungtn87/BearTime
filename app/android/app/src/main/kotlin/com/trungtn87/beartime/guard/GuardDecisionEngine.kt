package com.trungtn87.beartime.guard

data class TickEnvironment(
    val screenOn: Boolean,
    val keyguardLocked: Boolean,
    val inPhoneCall: Boolean,
    val foregroundPackage: String?,
    val foregroundClassName: String?,
    val exemptPackages: Set<String>,
)

data class TickDecision(
    val shouldDeduct: Boolean,
    val shouldShowOverlay: Boolean,
)

/**
 * Quyết định thuần Kotlin cho mỗi nhịp kiểm tra: có trừ phút không và có hiện màn hình khóa không.
 */
object GuardDecisionEngine {
    fun evaluate(state: GuardState, env: TickEnvironment): TickDecision {
        if (!env.screenOn || env.keyguardLocked || env.inPhoneCall) {
            return TickDecision(shouldDeduct = false, shouldShowOverlay = false)
        }

        val pkg = env.foregroundPackage
        if (pkg.isNullOrBlank()) {
            return TickDecision(shouldDeduct = false, shouldShowOverlay = false)
        }

        if (ExemptPackagesPolicy.isFamilyLinkLockScreen(pkg, env.foregroundClassName)) {
            return TickDecision(shouldDeduct = false, shouldShowOverlay = false)
        }

        if (ExemptPackagesPolicy.isExempt(pkg, env.exemptPackages)) {
            return TickDecision(shouldDeduct = false, shouldShowOverlay = false)
        }

        val isLocked = state.isForceLocked || state.remainingSeconds <= 0
        return TickDecision(
            shouldDeduct = !isLocked,
            shouldShowOverlay = isLocked,
        )
    }
}
