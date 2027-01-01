package com.trungtn87.beartime.parent

import android.content.Context
import android.content.SharedPreferences
import android.os.SystemClock
import android.provider.Settings
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64

data class PinStatus(
    val isSet: Boolean,
    val lockedRemainingMs: Long,
    val attemptsLeft: Int,
) {
    fun toMap(): Map<String, Any> = mapOf(
        "isSet" to isSet,
        "lockedRemainingMs" to lockedRemainingMs,
        "attemptsLeft" to attemptsLeft,
    )
}

data class PinSetResult(
    val ok: Boolean,
    val status: PinStatus,
    val errorCode: String? = null,
    val errorMessage: String? = null,
)

data class PinVerifyResult(
    val verified: Boolean,
    val status: PinStatus,
    val errorCode: String? = null,
    val errorMessage: String? = null,
) {
    fun toMap(): Map<String, Any> = mapOf(
        "verified" to verified,
        "isSet" to status.isSet,
        "lockedRemainingMs" to status.lockedRemainingMs,
        "attemptsLeft" to status.attemptsLeft,
    )
}

data class PinChangeResult(
    val changed: Boolean,
    val status: PinStatus,
    val errorCode: String? = null,
    val errorMessage: String? = null,
) {
    fun toMap(): Map<String, Any> = mapOf(
        "changed" to changed,
        "isSet" to status.isSet,
        "lockedRemainingMs" to status.lockedRemainingMs,
        "attemptsLeft" to status.attemptsLeft,
    )
}

internal data class StoredPinRecord(
    val saltBase64: String? = null,
    val hashBase64: String? = null,
    val lockout: PinLockoutState = PinLockoutState(),
) {
    val isSet: Boolean
        get() = !saltBase64.isNullOrBlank() && !hashBase64.isNullOrBlank()
}

internal interface ParentPinStorageBackend {
    fun read(): StoredPinRecord
    fun writeAtomic(record: StoredPinRecord)
}

private class SharedPrefsPinBackend(
    private val prefs: SharedPreferences,
) : ParentPinStorageBackend {
    override fun read(): StoredPinRecord = StoredPinRecord(
        saltBase64 = prefs.getString(KEY_SALT, null),
        hashBase64 = prefs.getString(KEY_HASH, null),
        lockout = PinLockoutState(
            failedAttempts = prefs.getInt(KEY_FAILED_ATTEMPTS, 0),
            lockedUntilElapsedMs = prefs.getLong(KEY_LOCKED_UNTIL_ELAPSED_MS, 0L),
            lockBootCount = prefs.getInt(KEY_LOCK_BOOT_COUNT, -1),
        ),
    )

    override fun writeAtomic(record: StoredPinRecord) {
        prefs.edit()
            .putString(KEY_SALT, record.saltBase64)
            .putString(KEY_HASH, record.hashBase64)
            .putInt(KEY_FAILED_ATTEMPTS, record.lockout.failedAttempts)
            .putLong(KEY_LOCKED_UNTIL_ELAPSED_MS, record.lockout.lockedUntilElapsedMs)
            .putInt(KEY_LOCK_BOOT_COUNT, record.lockout.lockBootCount)
            .commit()
    }

    companion object {
        private const val KEY_SALT = "pin_salt"
        private const val KEY_HASH = "pin_hash"
        private const val KEY_FAILED_ATTEMPTS = "failed_attempts"
        private const val KEY_LOCKED_UNTIL_ELAPSED_MS = "locked_until_elapsed_ms"
        private const val KEY_LOCK_BOOT_COUNT = "lock_boot_count"
    }
}

/**
 * Lưu trữ và kiểm tra mã PIN phụ huynh trong SharedPreferences `parent_pin`.
 *
 * - Lưu `SHA-256(salt + PIN)` với salt ngẫu nhiên 16 byte từ [SecureRandom].
 * - So sánh hằng thời gian bằng [MessageDigest.isEqual].
 * - Không bao giờ ghi PIN, salt hay hash ra log.
 */
class ParentPinStore internal constructor(
    private val backend: ParentPinStorageBackend,
    private val elapsedRealtimeProvider: () -> Long,
    private val bootCountProvider: () -> Int,
    private val secureRandom: SecureRandom = SecureRandom(),
) {
    private val lock = Any()

    fun getPinStatus(): PinStatus = synchronized(lock) {
        val current = backend.read()
        val evaluated = PinLockoutPolicy.evaluate(
            current = current.lockout,
            nowElapsedMs = elapsedRealtimeProvider(),
            currentBootCount = bootCountProvider(),
        )
        if (evaluated.stateChanged) {
            backend.writeAtomic(current.copy(lockout = evaluated.state))
        }
        PinStatus(
            isSet = current.isSet,
            lockedRemainingMs = evaluated.lockedRemainingMs,
            attemptsLeft = evaluated.attemptsLeft,
        )
    }

    fun setPin(pin: String): PinSetResult = synchronized(lock) {
        val current = backend.read()
        val evaluated = PinLockoutPolicy.evaluate(
            current = current.lockout,
            nowElapsedMs = elapsedRealtimeProvider(),
            currentBootCount = bootCountProvider(),
        )
        val status = PinStatus(
            isSet = current.isSet,
            lockedRemainingMs = evaluated.lockedRemainingMs,
            attemptsLeft = evaluated.attemptsLeft,
        )

        if (current.isSet) {
            return@synchronized PinSetResult(
                ok = false,
                status = status,
                errorCode = "PIN_ALREADY_SET",
                errorMessage = "Mã PIN đã được thiết lập trước đó.",
            )
        }
        if (!PinLockoutPolicy.isValidPinFormat(pin)) {
            return@synchronized PinSetResult(
                ok = false,
                status = status,
                errorCode = "INVALID_PIN",
                errorMessage = "Mã PIN phải gồm 4 đến 6 chữ số.",
            )
        }

        val (saltB64, hashB64) = hashNewPin(pin)
        val resetEval = PinLockoutPolicy.recordSuccess()
        backend.writeAtomic(
            StoredPinRecord(
                saltBase64 = saltB64,
                hashBase64 = hashB64,
                lockout = resetEval.state,
            ),
        )
        PinSetResult(
            ok = true,
            status = PinStatus(
                isSet = true,
                lockedRemainingMs = 0L,
                attemptsLeft = PinLockoutPolicy.MAX_FAILED_ATTEMPTS,
            ),
        )
    }

    fun verifyPin(pin: String): PinVerifyResult = synchronized(lock) {
        val current = backend.read()
        val nowElapsed = elapsedRealtimeProvider()
        val bootCount = bootCountProvider()
        val evaluated = PinLockoutPolicy.evaluate(current.lockout, nowElapsed, bootCount)
        if (evaluated.stateChanged) {
            backend.writeAtomic(current.copy(lockout = evaluated.state))
        }

        if (!current.isSet) {
            return@synchronized PinVerifyResult(
                verified = false,
                status = PinStatus(
                    isSet = false,
                    lockedRemainingMs = 0L,
                    attemptsLeft = PinLockoutPolicy.MAX_FAILED_ATTEMPTS,
                ),
                errorCode = "PIN_NOT_SET",
                errorMessage = "Chưa đặt mã PIN phụ huynh.",
            )
        }

        if (evaluated.isLocked) {
            return@synchronized PinVerifyResult(
                verified = false,
                status = PinStatus(
                    isSet = true,
                    lockedRemainingMs = evaluated.lockedRemainingMs,
                    attemptsLeft = 0,
                ),
            )
        }

        if (!PinLockoutPolicy.isValidPinFormat(pin)) {
            return@synchronized PinVerifyResult(
                verified = false,
                status = PinStatus(
                    isSet = true,
                    lockedRemainingMs = 0L,
                    attemptsLeft = evaluated.attemptsLeft,
                ),
                errorCode = "INVALID_PIN",
                errorMessage = "Mã PIN phải gồm 4 đến 6 chữ số.",
            )
        }

        val matches = matchesStoredPin(current, pin)
        if (matches) {
            val reset = PinLockoutPolicy.recordSuccess()
            backend.writeAtomic(current.copy(lockout = reset.state))
            return@synchronized PinVerifyResult(
                verified = true,
                status = PinStatus(
                    isSet = true,
                    lockedRemainingMs = 0L,
                    attemptsLeft = reset.attemptsLeft,
                ),
            )
        }

        val failed = PinLockoutPolicy.recordFailure(evaluated.state, nowElapsed, bootCount)
        backend.writeAtomic(current.copy(lockout = failed.state))
        PinVerifyResult(
            verified = false,
            status = PinStatus(
                isSet = true,
                lockedRemainingMs = failed.lockedRemainingMs,
                attemptsLeft = failed.attemptsLeft,
            ),
        )
    }

    fun changePin(oldPin: String, newPin: String): PinChangeResult = synchronized(lock) {
        val current = backend.read()
        val nowElapsed = elapsedRealtimeProvider()
        val bootCount = bootCountProvider()
        val evaluated = PinLockoutPolicy.evaluate(current.lockout, nowElapsed, bootCount)
        if (evaluated.stateChanged) {
            backend.writeAtomic(current.copy(lockout = evaluated.state))
        }

        if (!current.isSet) {
            return@synchronized PinChangeResult(
                changed = false,
                status = PinStatus(
                    isSet = false,
                    lockedRemainingMs = 0L,
                    attemptsLeft = PinLockoutPolicy.MAX_FAILED_ATTEMPTS,
                ),
                errorCode = "PIN_NOT_SET",
                errorMessage = "Chưa đặt mã PIN phụ huynh.",
            )
        }

        if (evaluated.isLocked) {
            return@synchronized PinChangeResult(
                changed = false,
                status = PinStatus(
                    isSet = true,
                    lockedRemainingMs = evaluated.lockedRemainingMs,
                    attemptsLeft = 0,
                ),
            )
        }

        if (!PinLockoutPolicy.isValidPinFormat(newPin)) {
            return@synchronized PinChangeResult(
                changed = false,
                status = PinStatus(
                    isSet = true,
                    lockedRemainingMs = 0L,
                    attemptsLeft = evaluated.attemptsLeft,
                ),
                errorCode = "INVALID_PIN",
                errorMessage = "Mã PIN mới phải gồm 4 đến 6 chữ số.",
            )
        }

        if (!PinLockoutPolicy.isValidPinFormat(oldPin)) {
            return@synchronized PinChangeResult(
                changed = false,
                status = PinStatus(
                    isSet = true,
                    lockedRemainingMs = 0L,
                    attemptsLeft = evaluated.attemptsLeft,
                ),
                errorCode = "INVALID_PIN",
                errorMessage = "Mã PIN cũ phải gồm 4 đến 6 chữ số.",
            )
        }

        val matches = matchesStoredPin(current, oldPin)
        if (!matches) {
            val failed = PinLockoutPolicy.recordFailure(evaluated.state, nowElapsed, bootCount)
            backend.writeAtomic(current.copy(lockout = failed.state))
            return@synchronized PinChangeResult(
                changed = false,
                status = PinStatus(
                    isSet = true,
                    lockedRemainingMs = failed.lockedRemainingMs,
                    attemptsLeft = failed.attemptsLeft,
                ),
            )
        }

        val (saltB64, hashB64) = hashNewPin(newPin)
        val reset = PinLockoutPolicy.recordSuccess()
        backend.writeAtomic(
            StoredPinRecord(
                saltBase64 = saltB64,
                hashBase64 = hashB64,
                lockout = reset.state,
            ),
        )
        PinChangeResult(
            changed = true,
            status = PinStatus(
                isSet = true,
                lockedRemainingMs = 0L,
                attemptsLeft = reset.attemptsLeft,
            ),
        )
    }

    private fun hashNewPin(pin: String): Pair<String, String> {
        val salt = ByteArray(SALT_BYTES)
        secureRandom.nextBytes(salt)
        val hash = sha256(salt, pin)
        val encoder = Base64.getEncoder()
        return encoder.encodeToString(salt) to encoder.encodeToString(hash)
    }

    private fun matchesStoredPin(record: StoredPinRecord, pin: String): Boolean {
        val saltB64 = record.saltBase64 ?: return false
        val hashB64 = record.hashBase64 ?: return false
        val decoder = Base64.getDecoder()
        val salt = try {
            decoder.decode(saltB64)
        } catch (_: IllegalArgumentException) {
            return false
        }
        val expectedHash = try {
            decoder.decode(hashB64)
        } catch (_: IllegalArgumentException) {
            return false
        }
        val actualHash = sha256(salt, pin)
        return MessageDigest.isEqual(expectedHash, actualHash)
    }

    private fun sha256(salt: ByteArray, pin: String): ByteArray {
        val digest = MessageDigest.getInstance("SHA-256")
        digest.update(salt)
        digest.update(pin.toByteArray(Charsets.UTF_8))
        return digest.digest()
    }

    companion object {
        private const val PREFS_NAME = "parent_pin"
        private const val SALT_BYTES = 16

        @Volatile
        private var instance: ParentPinStore? = null

        fun getInstance(context: Context): ParentPinStore {
            return instance ?: synchronized(this) {
                val appContext = context.applicationContext
                instance ?: ParentPinStore(
                    backend = SharedPrefsPinBackend(
                        appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE),
                    ),
                    elapsedRealtimeProvider = { SystemClock.elapsedRealtime() },
                    bootCountProvider = { readBootCount(appContext) },
                ).also { instance = it }
            }
        }

        private fun readBootCount(context: Context): Int {
            return try {
                Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, 0)
            } catch (_: RuntimeException) {
                0
            }
        }
    }
}
