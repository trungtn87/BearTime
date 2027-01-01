package com.trungtn87.beartime.guard

import android.content.Context
import android.content.SharedPreferences
import java.time.ZoneId
import java.util.concurrent.CopyOnWriteArraySet

data class GuardState(
    val remainingSeconds: Int,
    val earnedTodaySeconds: Int,
    val usedTodaySeconds: Int,
    val isForceLocked: Boolean,
    val lastResetDate: String = "",
) {
    /** Tên khóa phải khớp với `GuardState.fromMap` bên Dart. */
    fun toMap(): Map<String, Any> = mapOf(
        "remainingSeconds" to remainingSeconds,
        "earnedTodaySeconds" to earnedTodaySeconds,
        "usedTodaySeconds" to usedTodaySeconds,
        "isForceLocked" to isForceLocked,
        "lastResetDate" to lastResetDate,
    )
}

data class GuardAdjustResult(
    val state: GuardState,
    val appliedSeconds: Int,
) {
    fun toMap(): Map<String, Any> = state.toMap() + ("appliedSeconds" to appliedSeconds)
}

/** Giao diện lưu trữ tối giản để `GuardStateStore` kiểm thử được trên JVM. */
internal interface GuardStorageBackend {
    fun read(): GuardWalletSnapshot
    fun writeAtomic(snapshot: GuardWalletSnapshot)
}

private class SharedPrefsGuardBackend(
    private val prefs: SharedPreferences,
) : GuardStorageBackend {
    override fun read(): GuardWalletSnapshot = GuardWalletSnapshot(
        state = GuardState(
            remainingSeconds = prefs.getInt(KEY_REMAINING_SECONDS, 0).coerceAtLeast(0),
            earnedTodaySeconds = prefs.getInt(KEY_EARNED_TODAY_SECONDS, 0).coerceAtLeast(0),
            usedTodaySeconds = prefs.getInt(KEY_USED_TODAY_SECONDS, 0).coerceAtLeast(0),
            isForceLocked = prefs.getBoolean(KEY_IS_FORCE_LOCKED, false),
            lastResetDate = prefs.getString(KEY_LAST_RESET_DATE, "") ?: "",
        ),
        remainderMillis = prefs.getLong(KEY_REMAINDER_MILLIS, 0L).coerceIn(0L, 999L),
    )

    override fun writeAtomic(snapshot: GuardWalletSnapshot) {
        prefs.edit()
            .putInt(KEY_REMAINING_SECONDS, snapshot.state.remainingSeconds)
            .putInt(KEY_EARNED_TODAY_SECONDS, snapshot.state.earnedTodaySeconds)
            .putInt(KEY_USED_TODAY_SECONDS, snapshot.state.usedTodaySeconds)
            .putBoolean(KEY_IS_FORCE_LOCKED, snapshot.state.isForceLocked)
            .putString(KEY_LAST_RESET_DATE, snapshot.state.lastResetDate)
            .putLong(KEY_REMAINDER_MILLIS, snapshot.remainderMillis)
            .commit()
    }

    companion object {
        private const val KEY_REMAINING_SECONDS = "remainingSeconds"
        private const val KEY_EARNED_TODAY_SECONDS = "earnedTodaySeconds"
        private const val KEY_USED_TODAY_SECONDS = "usedTodaySeconds"
        private const val KEY_IS_FORCE_LOCKED = "isForceLocked"
        private const val KEY_LAST_RESET_DATE = "lastResetDate"
        private const val KEY_REMAINDER_MILLIS = "remainderMillis"
    }
}

/**
 * Nơi duy nhất giữ ví phút.
 *
 * Dùng một instance duy nhất (`getInstance`) cho cả `TimeGuardService` và Flutter.
 * Mọi thao tác đọc-sửa-ghi đều đồng bộ qua khóa nội bộ và ghi nguyên tử trong một giao dịch.
 */
class GuardStateStore internal constructor(
    private val backend: GuardStorageBackend,
    private val zoneIdProvider: () -> ZoneId = { ZoneId.systemDefault() },
) {
    private val lock = Any()
    private val listeners = CopyOnWriteArraySet<(GuardState) -> Unit>()

    @Volatile
    private var cached: GuardWalletSnapshot? = null

    fun addListener(listener: (GuardState) -> Unit) {
        listeners.add(listener)
    }

    fun removeListener(listener: (GuardState) -> Unit) {
        listeners.remove(listener)
    }

    fun load(nowWallMillis: Long = System.currentTimeMillis()): GuardState {
        var notifyState: GuardState? = null
        val result = synchronized(lock) {
            val current = readLocked()
            val (afterReset, changed) = GuardClockPolicy.applyDailyResetIfNeeded(
                snapshot = current,
                wallTimeMillis = nowWallMillis,
                zoneId = zoneIdProvider(),
            )
            if (changed) {
                writeLocked(afterReset)
                if (afterReset.state != current.state) {
                    notifyState = afterReset.state
                }
            }
            afterReset.state
        }
        notifyState?.let(::notifyListeners)
        return result
    }

    fun addRewardSeconds(
        seconds: Int,
        nowWallMillis: Long = System.currentTimeMillis(),
    ): GuardState {
        require(seconds > 0) { "seconds must be positive" }
        val updatedState = synchronized(lock) {
            val base = ensureResetLocked(nowWallMillis)
            val updated = base.copy(
                state = base.state.copy(
                    remainingSeconds = base.state.remainingSeconds + seconds,
                    earnedTodaySeconds = base.state.earnedTodaySeconds + seconds,
                ),
            )
            writeLocked(updated)
            updated.state
        }
        notifyListeners(updatedState)
        return updatedState
    }

    fun adjustRemainingSeconds(
        deltaSeconds: Int,
        nowWallMillis: Long = System.currentTimeMillis(),
    ): GuardAdjustResult {
        require(deltaSeconds != 0 && deltaSeconds in MIN_ADJUST_DELTA_SECONDS..MAX_ADJUST_DELTA_SECONDS) {
            "deltaSeconds must be non-zero and between $MIN_ADJUST_DELTA_SECONDS and $MAX_ADJUST_DELTA_SECONDS"
        }
        var shouldNotify = false
        val result = synchronized(lock) {
            val before = readLocked()
            val base = ensureResetLocked(nowWallMillis)
            val oldRemaining = base.state.remainingSeconds
            val newRemaining = (oldRemaining.toLong() + deltaSeconds.toLong())
                .coerceIn(0L, MAX_WALLET_SECONDS.toLong())
                .toInt()
            val applied = newRemaining - oldRemaining
            val newRemainder = if (newRemaining <= 0) 0L else base.remainderMillis
            val updated = base.copy(
                state = base.state.copy(remainingSeconds = newRemaining),
                remainderMillis = newRemainder,
            )
            if (updated != before) {
                writeLocked(updated)
            }
            shouldNotify = updated.state != before.state
            GuardAdjustResult(state = updated.state, appliedSeconds = applied)
        }
        if (shouldNotify) {
            notifyListeners(result.state)
        }
        return result
    }

    fun setForceLocked(
        locked: Boolean,
        nowWallMillis: Long = System.currentTimeMillis(),
    ): GuardState {
        var shouldNotify = false
        val updatedState = synchronized(lock) {
            val before = readLocked()
            val base = ensureResetLocked(nowWallMillis)
            val updated = base.copy(
                state = base.state.copy(isForceLocked = locked),
            )
            if (updated != before) {
                writeLocked(updated)
            }
            shouldNotify = updated.state != before.state
            updated.state
        }
        if (shouldNotify) {
            notifyListeners(updatedState)
        }
        return updatedState
    }

    fun setDebugRemainingSeconds(
        seconds: Int,
        nowWallMillis: Long = System.currentTimeMillis(),
    ): GuardState {
        require(seconds >= 0) { "seconds must be non-negative" }
        val updatedState = synchronized(lock) {
            val base = ensureResetLocked(nowWallMillis)
            val updated = base.copy(
                state = base.state.copy(remainingSeconds = seconds),
                remainderMillis = 0L,
            )
            writeLocked(updated)
            updated.state
        }
        notifyListeners(updatedState)
        return updatedState
    }

    fun deductElapsedMillis(
        deltaElapsedMillis: Long,
        nowWallMillis: Long = System.currentTimeMillis(),
    ): GuardState {
        var shouldNotify = false
        val resultState = synchronized(lock) {
            val before = readLocked()
            val base = ensureResetLocked(nowWallMillis)
            val (afterDeduct, _) = GuardClockPolicy.applyUsageDeduction(
                snapshot = base,
                deltaElapsedMillis = deltaElapsedMillis,
            )
            if (afterDeduct != before) {
                writeLocked(afterDeduct)
            }
            shouldNotify = afterDeduct.state != before.state
            afterDeduct.state
        }
        if (shouldNotify) {
            notifyListeners(resultState)
        }
        return resultState
    }

    private fun readLocked(): GuardWalletSnapshot {
        val current = cached
        if (current != null) return current
        val loaded = backend.read()
        cached = loaded
        return loaded
    }

    private fun writeLocked(snapshot: GuardWalletSnapshot) {
        backend.writeAtomic(snapshot)
        cached = snapshot
    }

    private fun ensureResetLocked(nowWallMillis: Long): GuardWalletSnapshot {
        val current = readLocked()
        val (afterReset, changed) = GuardClockPolicy.applyDailyResetIfNeeded(
            snapshot = current,
            wallTimeMillis = nowWallMillis,
            zoneId = zoneIdProvider(),
        )
        if (changed) {
            writeLocked(afterReset)
        }
        return afterReset
    }

    private fun notifyListeners(state: GuardState) {
        for (listener in listeners) {
            listener(state)
        }
    }

    companion object {
        private const val PREFS_NAME = "guard_state"
        const val MIN_ADJUST_DELTA_SECONDS = -3_600
        const val MAX_ADJUST_DELTA_SECONDS = 3_600
        const val MAX_WALLET_SECONDS = 86_400

        @Volatile
        private var instance: GuardStateStore? = null

        fun getInstance(context: Context): GuardStateStore {
            return instance ?: synchronized(this) {
                instance ?: GuardStateStore(
                    backend = SharedPrefsGuardBackend(
                        context.applicationContext.getSharedPreferences(
                            PREFS_NAME,
                            Context.MODE_PRIVATE,
                        ),
                    ),
                ).also { instance = it }
            }
        }
    }
}
