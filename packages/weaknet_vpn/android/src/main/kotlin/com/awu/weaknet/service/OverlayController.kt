/**
 * @desc 悬浮窗控制器：VPN 运行期间把监控小窗挂到 WindowManager 上
 */
package com.awu.weaknet.service

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import com.awu.weaknet.vpn.WeakNetVpnService
import kotlin.math.abs

/**
 * 悬浮窗：直接用原生 View 绘制，数据取自 [VpnStateHolder]，不依赖 Flutter 引擎。
 * 只应在 VPN 运行期间显示。
 */
object OverlayController {

    private const val TICK_MS = 500L
    private const val DRAG_THRESHOLD_PX = 8f

    private var windowManager: WindowManager? = null
    private var root: View? = null
    private var params: WindowManager.LayoutParams? = null
    private var handler: Handler? = null
    private var ticker: Runnable? = null

    private var nameView: TextView? = null
    private var speedView: TextView? = null
    private var sessionView: TextView? = null
    private var pauseView: TextView? = null

    val isShowing: Boolean get() = root != null

    fun show(context: Context) {
        if (root != null) return
        val wm = context.getSystemService(Context.WINDOW_SERVICE) as? WindowManager ?: return
        val view = buildView(context)
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = dp(context, 12)
            y = dp(context, 160)
        }
        attachDrag(view, lp, wm)
        try {
            wm.addView(view, lp)
        } catch (e: Exception) {
            return
        }
        windowManager = wm
        root = view
        params = lp
        startTicking()
    }

    fun hide() {
        stopTicking()
        val wm = windowManager
        val view = root
        if (wm != null && view != null) {
            try {
                wm.removeView(view)
            } catch (_: Exception) {
            }
        }
        windowManager = null
        root = null
        params = null
        nameView = null
        speedView = null
        sessionView = null
        pauseView = null
    }

    // ---- 视图构建 ----

    private fun buildView(context: Context): View {
        val card = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(context, 12), dp(context, 10), dp(context, 12), dp(context, 10))
            background = GradientDrawable().apply {
                cornerRadius = dp(context, 14).toFloat()
                setColor(Color.argb(235, 17, 20, 24))
            }
        }

        val titleRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        nameView = TextView(context).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            text = "WeakNet"
        }
        titleRow.addView(
            nameView,
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
        )
        pauseView = actionButton(context, "暂停") { togglePause() }
        titleRow.addView(pauseView)
        titleRow.addView(
            actionButton(context, "下一档") {
                LadderStepper.step(context, VpnStateHolder.activeProfile.value?.id)
            },
        )
        titleRow.addView(actionButton(context, "停止") { requestStop(context) })
        card.addView(titleRow)

        speedView = TextView(context).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
        }
        card.addView(speedView)

        sessionView = TextView(context).apply {
            setTextColor(Color.argb(200, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
        }
        card.addView(sessionView)

        updateUi()
        return card
    }

    private fun actionButton(
        context: Context,
        label: String,
        onClick: () -> Unit,
    ): TextView {
        return TextView(context).apply {
            text = label
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setPadding(dp(context, 8), dp(context, 4), dp(context, 8), dp(context, 4))
            background = GradientDrawable().apply {
                cornerRadius = dp(context, 8).toFloat()
                setColor(Color.argb(60, 255, 255, 255))
            }
            isClickable = true
            setOnClickListener { onClick() }
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun attachDrag(
        view: View,
        lp: WindowManager.LayoutParams,
        wm: WindowManager,
    ) {
        var downX = 0f
        var downY = 0f
        var startX = 0
        var startY = 0
        var dragging = false

        view.setOnTouchListener { _, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.rawX
                    downY = event.rawY
                    startX = lp.x
                    startY = lp.y
                    dragging = false
                    false // 不消费，子控件的点击仍可触发
                }

                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downX
                    val dy = event.rawY - downY
                    if (!dragging &&
                        (abs(dx) > DRAG_THRESHOLD_PX || abs(dy) > DRAG_THRESHOLD_PX)
                    ) {
                        dragging = true
                    }
                    if (dragging) {
                        lp.x = startX + dx.toInt()
                        lp.y = startY + dy.toInt()
                        try {
                            wm.updateViewLayout(view, lp)
                        } catch (_: Exception) {
                        }
                    }
                    dragging
                }

                else -> false
            }
        }
    }

    // ---- 数据刷新与交互 ----

    private fun startTicking() {
        val h = Handler(Looper.getMainLooper())
        val r = object : Runnable {
            override fun run() {
                updateUi()
                h.postDelayed(this, TICK_MS)
            }
        }
        handler = h
        ticker = r
        h.post(r)
    }

    private fun stopTicking() {
        ticker?.let { handler?.removeCallbacks(it) }
        handler = null
        ticker = null
    }

    private fun updateUi() {
        val stats = VpnStateHolder.stats.value
        nameView?.text = VpnStateHolder.activeProfile.value?.name ?: "WeakNet"
        speedView?.text =
            "↓ ${formatSpeed(stats.downloadSpeedBps)}   ↑ ${formatSpeed(stats.uploadSpeedBps)}"
        sessionView?.text = "TCP ${stats.activeTcpSessions}   UDP ${stats.activeUdpSessions}"
        pauseView?.text = if (VpnStateHolder.isPaused.value) "继续" else "暂停"
    }

    private fun togglePause() {
        VpnStateHolder.setPaused(!VpnStateHolder.isPaused.value)
        updateUi()
    }

    private fun requestStop(context: Context) {
        val intent = Intent(context, WeakNetVpnService::class.java).apply {
            action = WeakNetVpnService.ACTION_STOP
        }
        try {
            context.startService(intent)
        } catch (_: Exception) {
        }
    }

    private fun formatSpeed(bytesPerSecond: Long): String {
        if (bytesPerSecond <= 0) return "0 B/s"
        if (bytesPerSecond < 1024) return "$bytesPerSecond B/s"
        if (bytesPerSecond < 1024 * 1024) {
            return String.format("%.1f KB/s", bytesPerSecond / 1024.0)
        }
        return String.format("%.2f MB/s", bytesPerSecond / 1024.0 / 1024.0)
    }

    private fun dp(context: Context, value: Int): Int =
        (value * context.resources.displayMetrics.density).toInt()
}
