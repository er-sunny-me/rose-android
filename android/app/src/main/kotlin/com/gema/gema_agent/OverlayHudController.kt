package com.gema.gema_agent

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs

class OverlayHudController(
    private val context: Context,
    private val onStopRequested: () -> Unit,
    private val onQuickPrompt: ((String) -> Unit)? = null
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val windowManager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager

    private var rootView: LinearLayout? = null
    private var dotView: View? = null
    private var statusTextView: TextView? = null
    private var stopButtonView: TextView? = null
    private var layoutParams: WindowManager.LayoutParams? = null

    private var panelView: LinearLayout? = null
    private var panelParams: WindowManager.LayoutParams? = null
    private var panelResultView: TextView? = null
    private var panelInput: EditText? = null

    private fun dp(value: Int): Int {
        return TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            context.resources.displayMetrics
        ).toInt()
    }

    private fun overlayWindowType(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    fun show(initialText: String = "Rose • Listening", state: String = "listening") {
        mainHandler.post {
            if (!Settings.canDrawOverlays(context)) return@post
            if (rootView != null) {
                updateInternal(initialText, state)
                return@post
            }

            val container = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(11), dp(8), dp(9), dp(8))
                background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = dp(24).toFloat()
                    setColor(Color.parseColor("#E6111625"))
                    setStroke(dp(1), Color.parseColor("#664FC3F7"))
                }
                elevation = dp(8).toFloat()
            }

            val dot = View(context).apply {
                val size = dp(10)
                layoutParams = LinearLayout.LayoutParams(size, size).apply {
                    marginEnd = dp(8)
                }
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(colorForState(state))
                }
            }

            val label = TextView(context).apply {
                text = initialText
                setTextColor(Color.WHITE)
                textSize = 12f
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply {
                    marginEnd = dp(8)
                }
                maxWidth = dp(155)
            }

            val aiBtn = TextView(context).apply {
                text = "AI"
                setTextColor(Color.WHITE)
                textSize = 10.5f
                setPadding(dp(9), dp(4), dp(9), dp(4))
                background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = dp(12).toFloat()
                    setColor(Color.parseColor("#0284C7"))
                }
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply {
                    marginEnd = dp(4)
                }
            }

            val stopBtn = TextView(context).apply {
                text = "STOP"
                setTextColor(Color.WHITE)
                textSize = 10.5f
                setPadding(dp(8), dp(4), dp(8), dp(4))
                background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = dp(12).toFloat()
                    setColor(Color.parseColor("#D32F2F"))
                }
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply {
                    marginStart = dp(4)
                }
                visibility = if (state.lowercase() == "idle") View.GONE else View.VISIBLE
                setOnClickListener {
                    onStopRequested()
                }
            }

            container.addView(dot)
            container.addView(label)
            container.addView(aiBtn)
            container.addView(stopBtn)

            val params = WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                overlayWindowType(),
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT
            ).apply {
                gravity = Gravity.TOP or Gravity.START
                x = dp(16)
                y = dp(90)
            }

            // Whole floating pill supports BOTH drag AND tap anywhere to open/close popup
            val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
            var initialX = 0
            var initialY = 0
            var touchX = 0f
            var touchY = 0f
            var moved = false
            container.setOnTouchListener { _, event ->
                when (event.action) {
                    MotionEvent.ACTION_DOWN -> {
                        initialX = params.x
                        initialY = params.y
                        touchX = event.rawX
                        touchY = event.rawY
                        moved = false
                        true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = (event.rawX - touchX).toInt()
                        val dy = (event.rawY - touchY).toInt()
                        if (abs(dx) > touchSlop || abs(dy) > touchSlop) {
                            moved = true
                            params.x = initialX + dx
                            params.y = initialY + dy
                            try {
                                windowManager.updateViewLayout(container, params)
                                repositionPanelIfVisible()
                            } catch (_: Throwable) {
                            }
                        }
                        true
                    }
                    MotionEvent.ACTION_UP -> {
                        if (!moved) {
                            toggleQuickPanel()
                        }
                        true
                    }
                    else -> false
                }
            }

            try {
                windowManager.addView(container, params)
                rootView = container
                dotView = dot
                statusTextView = label
                stopButtonView = stopBtn
                layoutParams = params
            } catch (_: Throwable) {
            }
        }
    }

    private fun computePanelY(): Int {
        val dm = context.resources.displayMetrics
        val screenH = dm.heightPixels
        val pillY = layoutParams?.y ?: dp(90)
        val estimatedPanelH = dp(195)
        val belowY = pillY + dp(46)
        return if (belowY + estimatedPanelH <= screenH - dp(24)) {
            belowY
        } else {
            (pillY - estimatedPanelH - dp(10)).coerceAtLeast(dp(36))
        }
    }

    private fun repositionPanelIfVisible() {
        val pv = panelView ?: return
        val pp = panelParams ?: return
        pp.y = computePanelY()
        try {
            windowManager.updateViewLayout(pv, pp)
        } catch (_: Throwable) {
        }
    }

    fun openQuickPanel() {
        mainHandler.post {
            if (rootView == null) {
                show("Rose Ready • Quick AI", "idle")
            }
            mainHandler.postDelayed({
                toggleQuickPanel()
            }, 60L)
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun toggleQuickPanel() {
        if (panelView != null) {
            hideQuickPanel()
            return
        }
        if (!Settings.canDrawOverlays(context)) return

        val dm = context.resources.displayMetrics
        val panelWidth = (dm.widthPixels - dp(24)).coerceAtMost(dp(340))

        val panel = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(16).toFloat()
                setColor(Color.parseColor("#F50F172A"))
                setStroke(dp(1), Color.parseColor("#8038BDF8"))
            }
            elevation = dp(12).toFloat()
        }

        // Top bar
        val header = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val title = TextView(context).apply {
            text = "Rose Mercury Quick AI"
            setTextColor(Color.parseColor("#38BDF8"))
            textSize = 12.5f
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }
        val closeBtn = TextView(context).apply {
            text = "✕"
            setTextColor(Color.parseColor("#CBD5E1"))
            textSize = 15f
            setPadding(dp(10), dp(2), dp(4), dp(2))
            setOnClickListener { hideQuickPanel() }
        }
        header.addView(title)
        header.addView(closeBtn)
        panel.addView(header)

        // Preset Action Chips row
        val chipRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(8)
                bottomMargin = dp(8)
            }
        }

        fun makeChip(label: String, prompt: String): TextView {
            return TextView(context).apply {
                text = label
                setTextColor(Color.WHITE)
                textSize = 11f
                setPadding(dp(10), dp(6), dp(10), dp(6))
                background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = dp(10).toFloat()
                    setColor(Color.parseColor("#1E293B"))
                    setStroke(dp(1), Color.parseColor("#334155"))
                }
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply {
                    marginEnd = dp(6)
                }
                setOnClickListener {
                    submitOverlayPrompt(prompt)
                }
            }
        }

        chipRow.addView(
            makeChip(
                "Summarize",
                "Current screen ko get_screen_state se padho aur concise summary do."
            )
        )
        chipRow.addView(
            makeChip(
                "Reply Help",
                "Current screen pe jo message/chat hai uska smart reply draft karo ya chat input khula ho to type kar do."
            )
        )
        chipRow.addView(
            makeChip(
                "Fix Popup",
                "Screen check karo; agar koi permission, ad, ya error popup block kar raha hai to usse solve ya dismiss karo."
            )
        )
        panel.addView(chipRow)

        // Custom Input Row
        val inputRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val edit = EditText(context).apply {
            hint = "Ask or command over app..."
            setHintTextColor(Color.parseColor("#64748B"))
            setTextColor(Color.WHITE)
            textSize = 12.5f
            maxLines = 2
            imeOptions = EditorInfo.IME_ACTION_SEND
            setSingleLine(true)
            setPadding(dp(10), dp(7), dp(10), dp(7))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(10).toFloat()
                setColor(Color.parseColor("#1E293B"))
                setStroke(dp(1), Color.parseColor("#334155"))
            }
            layoutParams = LinearLayout.LayoutParams(
                0,
                LinearLayout.LayoutParams.WRAP_CONTENT,
                1f
            ).apply {
                marginEnd = dp(6)
            }
            setOnEditorActionListener { _, actionId, _ ->
                if (actionId == EditorInfo.IME_ACTION_SEND) {
                    val txt = text?.toString()?.trim() ?: ""
                    if (txt.isNotEmpty()) {
                        setText("")
                        submitOverlayPrompt(txt)
                    }
                    true
                } else {
                    false
                }
            }
        }
        val runBtn = TextView(context).apply {
            text = "Run"
            setTextColor(Color.WHITE)
            textSize = 11.5f
            setPadding(dp(12), dp(8), dp(12), dp(8))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(10).toFloat()
                setColor(Color.parseColor("#0284C7"))
            }
            setOnClickListener {
                val txt = edit.text?.toString()?.trim() ?: ""
                if (txt.isNotEmpty()) {
                    edit.setText("")
                    submitOverlayPrompt(txt)
                }
            }
        }
        inputRow.addView(edit)
        inputRow.addView(runBtn)
        panel.addView(inputRow)

        // Output Banner
        val resultTv = TextView(context).apply {
            setTextColor(Color.parseColor("#E2E8F0"))
            textSize = 12f
            maxLines = 6
            ellipsize = TextUtils.TruncateAt.END
            visibility = View.GONE
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(8)
            }
        }
        panel.addView(resultTv)

        val pParams = WindowManager.LayoutParams(
            panelWidth,
            WindowManager.LayoutParams.WRAP_CONTENT,
            overlayWindowType(),
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            y = computePanelY()
            softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
        }

        // Dismiss popup cleanly when user taps outside the panel
        panel.setOnTouchListener { _, ev ->
            if (ev.action == MotionEvent.ACTION_OUTSIDE) {
                hideQuickPanel()
                true
            } else {
                false
            }
        }

        try {
            windowManager.addView(panel, pParams)
            panelView = panel
            panelParams = pParams
            panelResultView = resultTv
            panelInput = edit
        } catch (_: Throwable) {
        }
    }

    private fun hideSoftKeyboard(view: View?) {
        if (view == null) return
        try {
            val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            imm?.hideSoftInputFromWindow(view.windowToken, 0)
        } catch (_: Throwable) {
        }
    }

    private fun submitOverlayPrompt(prompt: String) {
        mainHandler.post {
            hideSoftKeyboard(panelInput)
            panelResultView?.apply {
                text = "Running with Mercury..."
                visibility = View.VISIBLE
            }
            onQuickPrompt?.invoke(prompt)
        }
    }

    fun showResult(text: String) {
        mainHandler.post {
            if (panelView == null) {
                toggleQuickPanel()
            }
            panelResultView?.apply {
                this.text = text
                visibility = View.VISIBLE
            }
        }
    }

    private fun hideQuickPanel() {
        hideSoftKeyboard(panelInput)
        val pv = panelView ?: return
        try {
            windowManager.removeView(pv)
        } catch (_: Throwable) {
        }
        panelView = null
        panelParams = null
        panelResultView = null
        panelInput = null
    }

    fun update(text: String, state: String) {
        mainHandler.post {
            updateInternal(text, state)
        }
    }

    private fun updateInternal(text: String, state: String) {
        statusTextView?.text = text
        stopButtonView?.visibility =
            if (state.lowercase() == "idle") View.GONE else View.VISIBLE
        val bg = dotView?.background as? GradientDrawable
        bg?.setColor(colorForState(state))
    }

    fun hide() {
        mainHandler.post {
            hideQuickPanel()
            val v = rootView ?: return@post
            try {
                windowManager.removeView(v)
            } catch (_: Throwable) {
            }
            rootView = null
            dotView = null
            statusTextView = null
            stopButtonView = null
            layoutParams = null
        }
    }

    private fun colorForState(state: String): Int {
        return when (state.lowercase()) {
            "listening" -> Color.parseColor("#00E676")
            "speaking" -> Color.parseColor("#40C4FF")
            "acting" -> Color.parseColor("#FFAB40")
            "connecting" -> Color.parseColor("#B388FF")
            "error" -> Color.parseColor("#FF5252")
            else -> Color.parseColor("#90A4AE")
        }
    }
}
