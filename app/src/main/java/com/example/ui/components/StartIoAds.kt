package com.example.ui.components

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.Toast
import android.widget.FrameLayout
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalInspectionMode
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import com.example.BuildConfig
import com.startapp.sdk.ads.banner.Banner
import com.startapp.sdk.ads.banner.BannerListener
import com.startapp.sdk.adsbase.Ad
import com.startapp.sdk.adsbase.StartAppAd
import com.startapp.sdk.adsbase.StartAppSDK
import com.startapp.sdk.adsbase.adlisteners.AdDisplayListener
import com.startapp.sdk.adsbase.adlisteners.AdEventListener
import java.io.File

object StartIoAdManager {
    private const val TAG = "StartIoAdManager"
    const val STARTAPP_APP_ID = "210732074"

    // false = REAL ads (earn money, e.g. Rapido). Never tap your own real ads.
    // true = Start.io TEST ads ("Test campaign"; always show, earn nothing).
    private const val USE_TEST_ADS = false
    private const val RELOAD_BACKOFF_MS = 30_000L
    private const val MAX_WAIT_FOR_AD_MS = 2_500L

    // true = shows small on-screen messages about full-screen ad loading (for finding problems).
    // Set to false once ads work.
    private const val SHOW_AD_DEBUG_TOASTS = true
    private const val POLL_INTERVAL_MS = 150L

    @Volatile
    private var isInitialized = false

    @Volatile
    private var isInitializing = false

    @Volatile
    private var preloadedInningsAd: StartAppAd? = null

    @Volatile
    private var isPreloading = false

    @Volatile
    private var lastLoadFailureAtMs = 0L

    /** Removes the long URL/query part (it contains device identifiers) and keeps the reason readable. */
    private fun shortReason(raw: String?): String {
        val text = raw
            ?.replace("https://req.startappservice.com/1.5/", "")
            ?.replace(Regex("\\?\\S*"), "?...")
            ?.trim()
            .orEmpty()
        if (text.isEmpty()) return "no fill"
        return if (text.length > 120) "..." + text.takeLast(120) else text
    }

    private fun debugToast(context: Context, message: String) {
        if (!SHOW_AD_DEBUG_TOASTS) return
        Handler(Looper.getMainLooper()).post {
            runCatching {
                Toast.makeText(context, "[ads v4] $message", Toast.LENGTH_LONG).show()
            }
        }
    }

    private fun ensureWebViewCacheDirs(context: Context) {
        runCatching {
            val codeCacheRoot = File(context.cacheDir, "WebView/Default/HTTP Cache/Code Cache")
            File(codeCacheRoot, "wasm").mkdirs()
            File(codeCacheRoot, "js").mkdirs()
        }
    }

    fun ensureInitialized(context: Context) {
        val appContext = context.applicationContext ?: context
        ensureWebViewCacheDirs(appContext)

        if (isInitialized) {
            preloadInningsAd(appContext)
            return
        }
        if (isInitializing) return

        isInitializing = true
        runCatching {
            StartAppSDK.setTestAdsEnabled(USE_TEST_ADS)
            StartAppSDK.initParams(appContext, STARTAPP_APP_ID)
                .setReturnAdsEnabled(true)
                .setCallback {
                    isInitialized = true
                    isInitializing = false
                    preloadInningsAd(appContext)
                }
                .init()
        }.onFailure { err ->
            isInitializing = false
            Log.w(TAG, "Start.io SDK initialization skipped/failed: ${err.message}")
        }
    }

    fun preloadInningsAd(context: Context, force: Boolean = false) {
        val appContext = context.applicationContext ?: context
        if (!isInitialized) {
            ensureInitialized(appContext)
            return
        }

        val now = SystemClock.elapsedRealtime()
        if (!force && lastLoadFailureAtMs > 0L && (now - lastLoadFailureAtMs) < RELOAD_BACKOFF_MS) {
            return
        }

        val adInstance = preloadedInningsAd
            ?: runCatching { StartAppAd(appContext) }.getOrNull()?.also { preloadedInningsAd = it }
            ?: return

        val alreadyReady = runCatching { adInstance.isReady }.getOrDefault(false)
        if (alreadyReady || isPreloading) return

        isPreloading = true
        runCatching {
            var triedFullPage = false
            adInstance.loadAd(
                StartAppAd.AdMode.AUTOMATIC,
                object : AdEventListener {
                    override fun onReceiveAd(ad: Ad) {
                        isPreloading = false
                        lastLoadFailureAtMs = 0L
                        debugToast(appContext, "full-screen ad loaded")
                    }

                    override fun onFailedToReceiveAd(ad: Ad?) {
                        val reason = shortReason(ad?.errorMessage)
                        Log.w(TAG, "Full-screen ad unavailable ($reason)")
                        if (!triedFullPage) {
                            // Automatic mode found nothing: try a plain full-page ad once.
                            triedFullPage = true
                            var started = true
                            runCatching {
                                adInstance.loadAd(StartAppAd.AdMode.FULLPAGE, this)
                            }.onFailure { started = false }
                            if (started) {
                                debugToast(appContext, "automatic mode failed: $reason. Trying full-page ad...")
                                return
                            }
                        }
                        isPreloading = false
                        lastLoadFailureAtMs = SystemClock.elapsedRealtime()
                        debugToast(appContext, "full-screen ad failed: $reason")
                    }
                }
            )
        }.onFailure { err ->
            isPreloading = false
            lastLoadFailureAtMs = SystemClock.elapsedRealtime()
            Log.w(TAG, "Error preloading innings ad: ${err.message}")
        }
    }

    /**
     * Shows a full-screen ad, then calls [onProceed].
     * If no ad is ready yet, it asks for one and waits up to ~2.5 seconds for it to arrive
     * (instead of silently skipping it). If there is still no ad, [onProceed] runs without one.
     */
    fun showInningsAdAndPreload(
        context: Context,
        onProceed: () -> Unit
    ) {
        val appContext = context.applicationContext ?: context
        ensureInitialized(appContext)

        val mainExecutor = ContextCompat.getMainExecutor(appContext)
        var proceeded = false
        fun finishOnce() {
            mainExecutor.execute {
                if (!proceeded) {
                    proceeded = true
                    onProceed()
                }
            }
        }

        fun readyAdOrNull(): StartAppAd? {
            val ad = preloadedInningsAd ?: return null
            return if (runCatching { ad.isReady }.getOrDefault(false)) ad else null
        }

        fun showReadyAd(adToShow: StartAppAd) {
            // Clear current reference and immediately pre-load the next ad
            preloadedInningsAd = null
            isPreloading = false
            lastLoadFailureAtMs = 0L
            preloadInningsAd(appContext, force = true)

            val didShow = runCatching {
                adToShow.showAd(
                    object : AdDisplayListener {
                        override fun adHidden(ad: Ad) {
                            preloadInningsAd(appContext, force = true)
                            finishOnce()
                        }

                        override fun adDisplayed(ad: Ad) = Unit

                        override fun adClicked(ad: Ad) = Unit

                        override fun adNotDisplayed(ad: Ad) {
                            debugToast(appContext, "full-screen ad could not be displayed")
                            preloadInningsAd(appContext, force = true)
                            finishOnce()
                        }
                    }
                )
            }.getOrDefault(false)

            if (!didShow) {
                debugToast(appContext, "showAd() returned false")
                preloadInningsAd(appContext, force = true)
                finishOnce()
            }
        }

        val readyNow = readyAdOrNull()
        if (readyNow != null) {
            showReadyAd(readyNow)
            return
        }

        // No ad ready yet: request one and wait a short time for it.
        val startedAt = SystemClock.elapsedRealtime()
        preloadInningsAd(appContext, force = true)
        val handler = Handler(Looper.getMainLooper())

        fun waitForAd() {
            if (proceeded) return
            val ad = readyAdOrNull()
            if (ad != null) {
                showReadyAd(ad)
                return
            }
            val waitedMs = SystemClock.elapsedRealtime() - startedAt
            val loadFailed = !isPreloading && lastLoadFailureAtMs >= startedAt
            if (loadFailed || waitedMs >= MAX_WAIT_FOR_AD_MS) {
                finishOnce()
                return
            }
            handler.postDelayed({ waitForAd() }, POLL_INTERVAL_MS)
        }
        waitForAd()
    }
}

@Composable
fun StartIoBannerAd(
    modifier: Modifier = Modifier,
    includeNavBarPadding: Boolean = false
) {
    val context = LocalContext.current
    val isInEditMode = LocalInspectionMode.current

    LaunchedEffect(context) {
        if (!isInEditMode) {
            StartIoAdManager.ensureInitialized(context)
        }
    }

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .then(if (includeNavBarPadding) Modifier.navigationBarsPadding() else Modifier)
            .testTag("startio_bottom_banner_ad"),
        color = MaterialTheme.colorScheme.surfaceContainerLowest
    ) {
        Box(modifier = Modifier.fillMaxWidth()) {
            HorizontalDivider(
                modifier = Modifier.align(Alignment.TopCenter),
                color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f)
            )
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 50.dp),
                contentAlignment = Alignment.Center
            ) {
                if (!isInEditMode) {
                    AndroidView(
                        modifier = Modifier.fillMaxWidth(),
                        factory = { ctx ->
                            val container = FrameLayout(ctx).apply {
                                layoutParams = ViewGroup.LayoutParams(
                                    ViewGroup.LayoutParams.MATCH_PARENT,
                                    ViewGroup.LayoutParams.WRAP_CONTENT
                                )
                            }
                            runCatching {
                                StartIoAdManager.ensureInitialized(ctx)
                                var bannerRetries = 0
                                val banner = Banner(
                                    ctx,
                                    object : BannerListener {
                                        override fun onReceiveAd(view: View) {
                                            bannerRetries = 0
                                        }
                                        override fun onFailedToReceiveAd(view: View?) {
                                            Log.d("StartIoBannerAd", "Banner load deferred/failed")
                                            // Real ads can be slow to fill: try again a few times.
                                            if (bannerRetries < 6) {
                                                bannerRetries += 1
                                                view?.postDelayed({ (view as? Banner)?.loadAd() }, 20000L)
                                            }
                                        }
                                        override fun onImpression(view: View) = Unit
                                        override fun onClick(view: View) = Unit
                                    }
                                ).apply {
                                    loadAd()
                                }
                                val bannerLp = FrameLayout.LayoutParams(
                                    FrameLayout.LayoutParams.WRAP_CONTENT,
                                    FrameLayout.LayoutParams.WRAP_CONTENT,
                                    Gravity.CENTER_HORIZONTAL
                                )
                                container.addView(banner, bannerLp)
                            }.onFailure { err ->
                                Log.w("StartIoBannerAd", "Unable to create Start.io Banner: ${err.message}")
                            }
                            container
                        }
                    )
                }
            }
        }
    }
}
