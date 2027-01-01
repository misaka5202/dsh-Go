package io.github.ccch1mneyyy.dsh_app.pet

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.github.ccch1mneyyy.dsh_app.shortcuts.ScreenshotFiles
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.roundToInt

/** User-initiated, unmarked capture. Nothing is uploaded or written to shared storage here. */
internal object PetScreenshot {
    enum class Error { UNSUPPORTED, ACCESSIBILITY_REQUIRED, SECURE, BUSY, FAILED, TIMEOUT }
    data class Result(val path: String? = null, val error: Error? = null)

    private val main by lazy { Handler(Looper.getMainLooper()) }
    private val worker by lazy {
        Executors.newSingleThreadExecutor { r -> Thread(r, "dsh-pet-shot").apply { isDaemon = true } }
    }

    /**
     * Screen capture needs an accessibility service, and this build ships none: the answer is
     * always [Error.UNSUPPORTED]. Results are delivered once, on the main thread.
     */
    fun capture(context: Context, callback: (Result) -> Unit) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            main.post { callback(Result(error = Error.UNSUPPORTED)) }
            return
        }
        callback(Result(error = Error.UNSUPPORTED))
    }

    /** Drop a completed frame when its pet generation/gesture is no longer current. */
    fun discard(context: Context, path: String) {
        val cache = context.applicationContext.cacheDir
        worker.execute {
            runCatching { ScreenshotFiles.validate(cache, path)?.parentFile?.let(ScreenshotFiles::deleteSlot) }
        }
    }
}

/** Kept independent of Android callbacks so timeout/late completion races can be unit-tested. */
internal class PetScreenshotCompletion {
    private val done = AtomicBoolean(false)
    val finished: Boolean get() = done.get()
    fun tryFinish(): Boolean = done.compareAndSet(false, true)
}

internal object PetScreenshotPolicy {
    fun size(width: Int, height: Int): Pair<Int, Int> {
        require(width > 0 && height > 0)
        val scale = minOf(1.0, 2048.0 / max(width, height))
        return (width * scale).roundToInt().coerceAtLeast(1) to (height * scale).roundToInt().coerceAtLeast(1)
    }

    fun error(code: Int): PetScreenshot.Error = when (code) {
        AccessibilityService.ERROR_TAKE_SCREENSHOT_NO_ACCESSIBILITY_ACCESS -> PetScreenshot.Error.ACCESSIBILITY_REQUIRED
        AccessibilityService.ERROR_TAKE_SCREENSHOT_INTERVAL_TIME_SHORT -> PetScreenshot.Error.BUSY
        AccessibilityService.ERROR_TAKE_SCREENSHOT_INVALID_DISPLAY -> PetScreenshot.Error.UNSUPPORTED
        AccessibilityService.ERROR_TAKE_SCREENSHOT_SECURE_WINDOW -> PetScreenshot.Error.SECURE
        else -> PetScreenshot.Error.FAILED
    }
}
