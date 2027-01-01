package com.trungtn87.beartime.guard

sealed class ValidationResult<out T> {
    data class Ok<T>(val value: T) : ValidationResult<T>()
    data class Err(val code: String, val message: String) : ValidationResult<Nothing>()
}

/** Kiểm tra dữ liệu đầu vào cho các lệnh trên kênh `vn.kidguard/control`. */
object GuardMethodValidator {
    const val MAX_SECONDS_PER_CALL = 86_400
    const val MIN_ADJUST_DELTA_SECONDS = -3_600
    const val MAX_ADJUST_DELTA_SECONDS = 3_600

    val VALID_PERMISSIONS: Set<String> = setOf(
        "usageStats",
        "overlay",
        "notifications",
        "batteryOptimization",
        "appDetails",
    )

    fun validateAddRewardSeconds(raw: Any?): ValidationResult<Int> {
        val seconds = extractExactInt(raw)
            ?: return ValidationResult.Err("INVALID_ARGUMENT", "seconds must be an integer")
        if (seconds <= 0 || seconds > MAX_SECONDS_PER_CALL) {
            return ValidationResult.Err(
                "INVALID_ARGUMENT",
                "seconds must be between 1 and $MAX_SECONDS_PER_CALL",
            )
        }
        return ValidationResult.Ok(seconds)
    }

    fun validateAdjustRemainingSeconds(raw: Any?): ValidationResult<Int> {
        val delta = extractExactInt(raw)
            ?: return ValidationResult.Err("INVALID_ARGUMENT", "delta must be an integer")
        if (delta == 0 || delta !in MIN_ADJUST_DELTA_SECONDS..MAX_ADJUST_DELTA_SECONDS) {
            return ValidationResult.Err(
                "INVALID_ARGUMENT",
                "delta must be non-zero and between $MIN_ADJUST_DELTA_SECONDS and $MAX_ADJUST_DELTA_SECONDS",
            )
        }
        return ValidationResult.Ok(delta)
    }

    fun validateSetForceLocked(raw: Any?): ValidationResult<Boolean> {
        val locked = raw as? Boolean
            ?: return ValidationResult.Err("INVALID_ARGUMENT", "locked must be a boolean")
        return ValidationResult.Ok(locked)
    }

    fun validateSetDebugRemainingSeconds(
        raw: Any?,
        isDebugBuild: Boolean,
    ): ValidationResult<Int> {
        if (!isDebugBuild) {
            return ValidationResult.Err(
                "FORBIDDEN",
                "setDebugRemainingSeconds is only available in debug builds",
            )
        }
        val seconds = extractExactInt(raw)
            ?: return ValidationResult.Err("INVALID_ARGUMENT", "seconds must be an integer")
        if (seconds < 0 || seconds > MAX_SECONDS_PER_CALL) {
            return ValidationResult.Err(
                "INVALID_ARGUMENT",
                "seconds must be between 0 and $MAX_SECONDS_PER_CALL",
            )
        }
        return ValidationResult.Ok(seconds)
    }

    fun validatePermissionName(raw: Any?): ValidationResult<String> {
        val name = raw as? String
        if (name.isNullOrBlank() || name !in VALID_PERMISSIONS) {
            return ValidationResult.Err(
                "INVALID_ARGUMENT",
                "permission must be one of ${VALID_PERMISSIONS.sorted().joinToString()}",
            )
        }
        return ValidationResult.Ok(name)
    }

    private fun extractExactInt(raw: Any?): Int? = when (raw) {
        is Int -> raw
        is Long -> if (raw in Int.MIN_VALUE..Int.MAX_VALUE) raw.toInt() else null
        else -> null
    }
}
