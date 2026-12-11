package com.gema.gema_agent

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.ColorSpace
import android.graphics.Path
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.DisplayMetrics
import android.view.Display
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import java.io.ByteArrayOutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

data class ScreenElementRecord(
    val id: String,
    val bounds: Rect,
    val centerX: Int,
    val centerY: Int,
    val text: String?,
    val contentDescription: String?,
    val resourceId: String?,
    val className: String?,
    val clickable: Boolean,
    val editable: Boolean,
    val scrollable: Boolean,
    val checkable: Boolean,
    val checked: Boolean,
    val focused: Boolean,
    val enabled: Boolean,
    val isPassword: Boolean
) {
    fun toMap(): Map<String, Any?> {
        val m = HashMap<String, Any?>()
        m["id"] = id
        if (!text.isNullOrEmpty()) m["text"] = if (isPassword) "••••••" else text
        if (!contentDescription.isNullOrEmpty()) m["desc"] = contentDescription
        if (!resourceId.isNullOrEmpty()) m["resId"] = resourceId
        if (!className.isNullOrEmpty()) m["type"] = className
        m["bounds"] = listOf(bounds.left, bounds.top, bounds.right, bounds.bottom)
        m["center"] = listOf(centerX, centerY)
        if (clickable) m["clickable"] = true
        if (editable) m["editable"] = true
        if (scrollable) m["scrollable"] = true
        if (checkable) {
            m["checkable"] = true
            m["checked"] = checked
        }
        if (focused) m["focused"] = true
        if (!enabled) m["enabled"] = false
        return m
    }
}

class AgentAccessibilityService : AccessibilityService() {

    companion object {
        @Volatile
        var instance: AgentAccessibilityService? = null
            private set

        @Volatile
        var onStatusChanged: ((Boolean) -> Unit)? = null

        fun isConnected(): Boolean = instance != null

        // Macro Recorder live capture (Update 4). Clicks only: element
        // text/description/view-id + package, never typed text, never
        // password/OTP fields. Recording is explicit start/stop from
        // the Macros screen and capped at 50 steps.
        @Volatile
        var macroRecording: Boolean = false
            private set

        private val capturedMacroSteps =
            java.util.Collections.synchronizedList(mutableListOf<Map<String, Any?>>())

        @Volatile
        private var lastCapturedAtMs: Long = 0L

        @Volatile
        private var lastCapturedKey: String = ""

        @Volatile
        private var lastRecordedPackage: String = ""

        fun startMacroRecording(): Boolean {
            if (instance == null) return false
            synchronized(capturedMacroSteps) { capturedMacroSteps.clear() }
            lastCapturedKey = ""
            lastRecordedPackage = ""
            macroRecording = true
            return true
        }

        fun stopMacroRecording(): List<Map<String, Any?>> {
            macroRecording = false
            synchronized(capturedMacroSteps) {
                return capturedMacroSteps.toList()
            }
        }

        fun macroRecordingStatus(): Map<String, Any?> = mapOf(
            "ok" to true,
            "recording" to macroRecording,
            "accessibilityConnected" to isConnected(),
            "capturedSteps" to synchronized(capturedMacroSteps) {
                capturedMacroSteps.size
            }
        )

        internal fun captureMacroStep(step: Map<String, Any?>) {
            val now = System.currentTimeMillis()
            val key = step.entries.joinToString("|") { "${it.key}=${it.value}" }
            // Same element tapped twice in a burst = one step.
            if (key == lastCapturedKey && now - lastCapturedAtMs < 900L) return
            lastCapturedKey = key
            lastCapturedAtMs = now
            synchronized(capturedMacroSteps) {
                if (capturedMacroSteps.size < 50) capturedMacroSteps.add(step)
            }
        }

        internal fun noteRecordedPackage(pkg: String): Boolean {
            if (pkg == lastRecordedPackage) return false
            lastRecordedPackage = pkg
            return true
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val lastElements = ConcurrentHashMap<String, ScreenElementRecord>()
    @Volatile
    var currentPackageName: String = ""
        private set

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        onStatusChanged?.invoke(true)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val pkg = event?.packageName?.toString()
        if (!pkg.isNullOrBlank()) {
            currentPackageName = pkg
        }
        if (event == null || !macroRecording) return
        try {
            captureMacroEvent(event, pkg ?: "")
        } catch (_: Throwable) {
            // Recording must never crash the accessibility service.
        }
    }

    private fun captureMacroEvent(event: AccessibilityEvent, pkg: String) {
        if (pkg.isBlank() || pkg == packageName) return
        if (pkg == "com.android.systemui") return
        when (event.eventType) {
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED -> {
                if (pkg.contains("launcher", ignoreCase = true)) return
                if (noteRecordedPackage(pkg)) {
                    captureMacroStep(
                        mapOf(
                            "type" to "openApp",
                            "app" to pkg,
                            "packageName" to pkg
                        )
                    )
                }
            }
            AccessibilityEvent.TYPE_VIEW_CLICKED,
            AccessibilityEvent.TYPE_VIEW_LONG_CLICKED -> {
                val node = event.source ?: return
                // Privacy: never capture typed text or secret fields.
                if (node.isPassword || node.isEditable) return
                val text = node.text?.toString()?.trim().orEmpty()
                val desc = node.contentDescription?.toString()?.trim().orEmpty()
                val resId = node.viewIdResourceName
                    ?.substringAfterLast('/')?.trim().orEmpty()
                val query = when {
                    text.isNotEmpty() && text.length <= 80 -> text
                    desc.isNotEmpty() && desc.length <= 80 -> desc
                    else -> ""
                }
                if (query.isEmpty() && resId.isEmpty()) return
                // OTP/banking-looking labels are not recorded as taps.
                val lower = query.lowercase()
                if (lower.contains("otp") || lower.contains("upi pin") ||
                    lower.contains("password")
                ) return
                val step = HashMap<String, Any?>()
                step["type"] = "tapElement"
                if (query.isNotEmpty()) step["query"] = query
                if (resId.isNotEmpty()) step["resourceId"] = resId
                step["packageName"] = pkg
                try {
                    val rect = Rect()
                    node.getBoundsInScreen(rect)
                    val (screenW, screenH) = getScreenDimensions()
                    if (screenW > 0 && screenH > 0 && rect.width() > 0) {
                        step["xRatio"] =
                            ((rect.left + rect.right) / 2.0 / screenW)
                                .coerceIn(0.0, 1.0)
                        step["yRatio"] =
                            ((rect.top + rect.bottom) / 2.0 / screenH)
                                .coerceIn(0.0, 1.0)
                    }
                } catch (_: Throwable) {
                }
                captureMacroStep(step)
            }
        }
    }

    override fun onInterrupt() {
        // No-op
    }

    override fun onDestroy() {
        macroRecording = false
        instance = null
        lastElements.clear()
        onStatusChanged?.invoke(false)
        super.onDestroy()
    }

    fun getScreenDimensions(): Pair<Int, Int> {
        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val b = wm.currentWindowMetrics.bounds
            Pair(b.width(), b.height())
        } else {
            val dm = DisplayMetrics()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealMetrics(dm)
            Pair(dm.widthPixels, dm.heightPixels)
        }
    }

    fun getScreenState(includeAll: Boolean = false): Map<String, Any?> {
        val (screenW, screenH) = getScreenDimensions()
        val elements = mutableListOf<ScreenElementRecord>()
        lastElements.clear()
        val counter = AtomicInteger(1)

        val roots = collectWindowRoots()
        var activePkg = currentPackageName
        val rootNode = rootInActiveWindow
        if (rootNode?.packageName != null) {
            activePkg = rootNode.packageName.toString()
            currentPackageName = activePkg
        }

        for (root in roots) {
            traverseNode(
                node = root,
                screenW = screenW,
                screenH = screenH,
                includeAll = includeAll,
                counter = counter,
                out = elements,
                maxElements = 150
            )
        }

        for (el in elements) {
            lastElements[el.id] = el
        }

        return mapOf(
            "ok" to true,
            "packageName" to activePkg,
            "screenWidth" to screenW,
            "screenHeight" to screenH,
            "elementCount" to elements.size,
            "elements" to elements.map { it.toMap() }
        )
    }

    private fun collectWindowRoots(): List<AccessibilityNodeInfo> {
        val list = mutableListOf<AccessibilityNodeInfo>()
        try {
            val activeWindows = windows
            if (!activeWindows.isNullOrEmpty()) {
                for (win in activeWindows) {
                    if (win.type == AccessibilityWindowInfo.TYPE_APPLICATION ||
                        win.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD ||
                        win.type == AccessibilityWindowInfo.TYPE_SYSTEM
                    ) {
                        win.root?.let { list.add(it) }
                    }
                }
            }
        } catch (_: Throwable) {
        }
        if (list.isEmpty()) {
            rootInActiveWindow?.let { list.add(it) }
        }
        return list
    }

    private fun traverseNode(
        node: AccessibilityNodeInfo?,
        screenW: Int,
        screenH: Int,
        includeAll: Boolean,
        counter: AtomicInteger,
        out: MutableList<ScreenElementRecord>,
        maxElements: Int
    ) {
        if (node == null || out.size >= maxElements) return

        val rect = Rect()
        node.getBoundsInScreen(rect)
        val visible = node.isVisibleToUser &&
            rect.width() > 0 && rect.height() > 0 &&
            rect.right > 0 && rect.bottom > 0 &&
            rect.left < screenW && rect.top < screenH

        if (visible) {
            val text = node.text?.toString()?.trim()
            val desc = node.contentDescription?.toString()?.trim()
            val fullResId = node.viewIdResourceName
            val shortResId = fullResId?.substringAfterLast('/')
            val shortClass = node.className?.toString()?.substringAfterLast('.')
            val isClickable = node.isClickable || node.isLongClickable
            val isEditable = node.isEditable
            val isScrollable = node.isScrollable
            val isCheckable = node.isCheckable

            val meaningful = includeAll ||
                !text.isNullOrEmpty() ||
                !desc.isNullOrEmpty() ||
                isClickable ||
                isEditable ||
                isScrollable ||
                isCheckable

            if (meaningful) {
                val clippedLeft = rect.left.coerceIn(0, screenW)
                val clippedTop = rect.top.coerceIn(0, screenH)
                val clippedRight = rect.right.coerceIn(0, screenW)
                val clippedBottom = rect.bottom.coerceIn(0, screenH)

                if (clippedRight > clippedLeft && clippedBottom > clippedTop) {
                    val id = "e${counter.getAndIncrement()}"
                    val cx = (clippedLeft + clippedRight) / 2
                    val cy = (clippedTop + clippedBottom) / 2
                    out.add(
                        ScreenElementRecord(
                            id = id,
                            bounds = Rect(clippedLeft, clippedTop, clippedRight, clippedBottom),
                            centerX = cx,
                            centerY = cy,
                            text = text,
                            contentDescription = desc,
                            resourceId = shortResId,
                            className = shortClass,
                            clickable = isClickable,
                            editable = isEditable,
                            scrollable = isScrollable,
                            checkable = isCheckable,
                            checked = node.isChecked,
                            focused = node.isFocused,
                            enabled = node.isEnabled,
                            isPassword = node.isPassword
                        )
                    )
                }
            }
        }

        val childCount = node.childCount
        for (i in 0 until childCount) {
            if (out.size >= maxElements) break
            val child = node.getChild(i)
            traverseNode(child, screenW, screenH, includeAll, counter, out, maxElements)
        }
    }

    fun captureScreenshotBase64(
        maxWidth: Int = 720,
        quality: Int = 60,
        callback: (Result<String>) -> Unit
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            callback(Result.failure(UnsupportedOperationException("Screenshot via Accessibility requires Android 11+ (API 30+)")))
            return
        }
        try {
            takeScreenshot(
                Display.DEFAULT_DISPLAY,
                mainExecutor,
                object : TakeScreenshotCallback {
                    override fun onSuccess(screenshot: ScreenshotResult) {
                        try {
                            val hwBuffer = screenshot.hardwareBuffer
                            val colorSpace = screenshot.colorSpace ?: ColorSpace.get(ColorSpace.Named.SRGB)
                            val hwBitmap = Bitmap.wrapHardwareBuffer(hwBuffer, colorSpace)
                            if (hwBitmap == null) {
                                hwBuffer.close()
                                callback(Result.failure(IllegalStateException("Failed to wrap screenshot hardware buffer")))
                                return
                            }
                            val softBitmap = hwBitmap.copy(Bitmap.Config.ARGB_8888, false)
                            hwBitmap.recycle()
                            hwBuffer.close()

                            if (softBitmap == null) {
                                callback(Result.failure(IllegalStateException("Failed to copy screenshot bitmap")))
                                return
                            }

                            val finalBitmap = if (softBitmap.width > maxWidth) {
                                val ratio = maxWidth.toFloat() / softBitmap.width.toFloat()
                                val targetH = (softBitmap.height * ratio).toInt().coerceAtLeast(1)
                                val scaled = Bitmap.createScaledBitmap(softBitmap, maxWidth, targetH, true)
                                softBitmap.recycle()
                                scaled
                            } else {
                                softBitmap
                            }

                            val baos = ByteArrayOutputStream()
                            finalBitmap.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(25, 95), baos)
                            finalBitmap.recycle()
                            val b64 = Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP)
                            callback(Result.success(b64))
                        } catch (t: Throwable) {
                            callback(Result.failure(t))
                        }
                    }

                    override fun onFailure(errorCode: Int) {
                        callback(Result.failure(IllegalStateException("takeScreenshot failed with error code $errorCode")))
                    }
                }
            )
        } catch (t: Throwable) {
            callback(Result.failure(t))
        }
    }

    fun performTap(x: Float, y: Float, durationMs: Long = 70L, callback: (Boolean, String?) -> Unit) {
        val (w, h) = getScreenDimensions()
        val safeX = x.coerceIn(1f, (w - 1).toFloat())
        val safeY = y.coerceIn(1f, (h - 1).toFloat())
        val path = Path().apply { moveTo(safeX, safeY) }
        val stroke = GestureDescription.StrokeDescription(path, 0L, durationMs.coerceIn(20L, 2000L))
        dispatchSingleGesture(stroke, callback)
    }

    fun performDoubleTap(x: Float, y: Float, callback: (Boolean, String?) -> Unit) {
        val (w, h) = getScreenDimensions()
        val safeX = x.coerceIn(1f, (w - 1).toFloat())
        val safeY = y.coerceIn(1f, (h - 1).toFloat())
        val path1 = Path().apply { moveTo(safeX, safeY) }
        val path2 = Path().apply { moveTo(safeX, safeY) }
        val s1 = GestureDescription.StrokeDescription(path1, 0L, 50L)
        val s2 = GestureDescription.StrokeDescription(path2, 120L, 50L)
        val gesture = GestureDescription.Builder().addStroke(s1).addStroke(s2).build()
        dispatchGestureWithCallback(gesture, callback)
    }

    fun performSwipe(
        startX: Float,
        startY: Float,
        endX: Float,
        endY: Float,
        durationMs: Long = 350L,
        callback: (Boolean, String?) -> Unit
    ) {
        val (w, h) = getScreenDimensions()
        val sx = startX.coerceIn(1f, (w - 1).toFloat())
        val sy = startY.coerceIn(1f, (h - 1).toFloat())
        val ex = endX.coerceIn(1f, (w - 1).toFloat())
        val ey = endY.coerceIn(1f, (h - 1).toFloat())
        val path = Path().apply {
            moveTo(sx, sy)
            lineTo(ex, ey)
        }
        val stroke = GestureDescription.StrokeDescription(path, 0L, durationMs.coerceIn(80L, 2500L))
        dispatchSingleGesture(stroke, callback)
    }

    fun performScroll(direction: String, distanceFraction: Float = 0.55f, callback: (Boolean, String?) -> Unit) {
        val (w, h) = getScreenDimensions()
        val frac = distanceFraction.coerceIn(0.2f, 0.85f)
        val cx = w / 2f
        val cy = h / 2f
        val halfH = (h * frac) / 2f
        val halfW = (w * frac) / 2f

        when (direction.lowercase()) {
            "down" -> performSwipe(cx, cy + halfH, cx, cy - halfH, 360L, callback)
            "up" -> performSwipe(cx, cy - halfH, cx, cy + halfH, 360L, callback)
            "right" -> performSwipe(cx + halfW, cy, cx - halfW, cy, 320L, callback)
            "left" -> performSwipe(cx - halfW, cy, cx + halfW, cy, 320L, callback)
            else -> callback(false, "Unknown scroll direction: $direction")
        }
    }

    fun tapElement(
        elementId: String?,
        query: String?,
        longPress: Boolean = false,
        callback: (Boolean, Map<String, Any?>) -> Unit
    ) {
        // Refresh if elementId not in cache or query is provided
        if (!elementId.isNullOrBlank()) {
            val cached = lastElements[elementId]
            if (cached != null) {
                val node = findLiveNodeMatching(cached)
                if (node != null && !longPress && tryNodeClick(node)) {
                    callback(true, mapOf("method" to "accessibility_click", "element" to cached.toMap()))
                    return
                }
                val dur = if (longPress) 800L else 70L
                performTap(cached.centerX.toFloat(), cached.centerY.toFloat(), dur) { ok, err ->
                    callback(
                        ok,
                        mapOf(
                            "method" to "gesture_tap",
                            "x" to cached.centerX,
                            "y" to cached.centerY,
                            "element" to cached.toMap(),
                            "error" to err
                        )
                    )
                }
                return
            }
        }

        // Search live UI tree by query
        getScreenState(includeAll = false)
        if (!elementId.isNullOrBlank()) {
            val rec = lastElements[elementId]
            if (rec != null) {
                val dur = if (longPress) 800L else 70L
                performTap(rec.centerX.toFloat(), rec.centerY.toFloat(), dur) { ok, err ->
                    callback(ok, mapOf("method" to "gesture_tap", "element" to rec.toMap(), "error" to err))
                }
                return
            }
        }

        if (!query.isNullOrBlank()) {
            val q = query.trim().lowercase()
            val match = lastElements.values.firstOrNull {
                it.text?.lowercase() == q || it.contentDescription?.lowercase() == q
            } ?: lastElements.values.firstOrNull {
                it.text?.lowercase()?.contains(q) == true ||
                    it.contentDescription?.lowercase()?.contains(q) == true ||
                    it.resourceId?.lowercase()?.contains(q) == true
            }

            if (match != null) {
                val node = findLiveNodeMatching(match)
                if (node != null && !longPress && tryNodeClick(node)) {
                    callback(true, mapOf("method" to "accessibility_click", "element" to match.toMap()))
                    return
                }
                val dur = if (longPress) 800L else 70L
                performTap(match.centerX.toFloat(), match.centerY.toFloat(), dur) { ok, err ->
                    callback(
                        ok,
                        mapOf(
                            "method" to "gesture_tap",
                            "x" to match.centerX,
                            "y" to match.centerY,
                            "element" to match.toMap(),
                            "error" to err
                        )
                    )
                }
                return
            }
        }

        callback(false, mapOf("error" to "Element not found on current screen"))
    }

    fun typeText(
        text: String,
        elementId: String?,
        query: String?,
        append: Boolean = false,
        submit: Boolean = false,
        callback: (Boolean, Map<String, Any?>) -> Unit
    ) {
        var targetNode: AccessibilityNodeInfo? = null
        var matchedRecord: ScreenElementRecord? = null

        if (!elementId.isNullOrBlank()) {
            val cached = lastElements[elementId]
            if (cached != null) {
                matchedRecord = cached
                targetNode = findLiveNodeMatching(cached)
            }
        }

        if (targetNode == null && !query.isNullOrBlank()) {
            getScreenState(includeAll = false)
            val q = query.trim().lowercase()
            matchedRecord = lastElements.values.firstOrNull {
                it.editable && (
                    it.text?.lowercase()?.contains(q) == true ||
                        it.contentDescription?.lowercase()?.contains(q) == true ||
                        it.resourceId?.lowercase()?.contains(q) == true
                    )
            } ?: lastElements.values.firstOrNull {
                it.text?.lowercase()?.contains(q) == true ||
                    it.contentDescription?.lowercase()?.contains(q) == true
            }
            if (matchedRecord != null) {
                targetNode = findLiveNodeMatching(matchedRecord)
            }
        }

        if (targetNode == null) {
            targetNode = rootInActiveWindow?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        }
        if (targetNode == null) {
            targetNode = findFirstEditableNode(rootInActiveWindow)
        }

        if (targetNode == null && matchedRecord != null) {
            // Tap coordinates first, then try focused node
            performTap(matchedRecord.centerX.toFloat(), matchedRecord.centerY.toFloat(), 60L) { _, _ ->
                mainHandler.postDelayed({
                    val focused = rootInActiveWindow?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
                        ?: findFirstEditableNode(rootInActiveWindow)
                    if (focused != null) {
                        applyTextToNode(focused, text, append, submit, callback)
                    } else {
                        callback(false, mapOf("error" to "Could not focus input field"))
                    }
                }, 250L)
            }
            return
        }

        if (targetNode == null) {
            callback(false, mapOf("error" to "No editable input field found on screen"))
            return
        }

        applyTextToNode(targetNode, text, append, submit, callback)
    }

    private fun applyTextToNode(
        node: AccessibilityNodeInfo,
        text: String,
        append: Boolean,
        submit: Boolean,
        callback: (Boolean, Map<String, Any?>) -> Unit
    ) {
        node.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
        node.performAction(AccessibilityNodeInfo.ACTION_CLICK)

        val finalText = if (append && !node.text.isNullOrEmpty()) {
            "${node.text}$text"
        } else {
            text
        }

        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, finalText)
        }
        var ok = node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)

        if (!ok) {
            // Fallback to clipboard + paste
            val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            clipboard.setPrimaryClip(ClipData.newPlainText("gema_input", finalText))
            ok = node.performAction(AccessibilityNodeInfo.ACTION_PASTE)
        }

        if (ok && submit) {
            mainHandler.postDelayed({
                var submitted = false
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    submitted = node.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
                }
                callback(true, mapOf("typed" to finalText, "submitted" to submitted))
            }, 150L)
        } else {
            callback(ok, if (ok) mapOf("typed" to finalText) else mapOf("error" to "Failed to set text on node"))
        }
    }

    // ------------------------------------------------ Credential Locker

    fun currentForegroundPackage(): String {
        val rootPkg = rootInActiveWindow?.packageName?.toString()
        return if (!rootPkg.isNullOrBlank()) rootPkg else currentPackageName
    }

    /** Best-effort browser domain from the URL bar. Empty when the
     * foreground app is not a known browser or no URL is visible —
     * the vault then refuses domain-based fill (anti-phishing). */
    fun currentBrowserDomain(): String {
        val browsers = setOf(
            "com.android.chrome", "com.chrome.beta", "com.chrome.dev",
            "org.mozilla.firefox", "org.mozilla.fenix",
            "com.microsoft.emmx", "com.opera.browser", "com.opera.mini.native",
            "com.brave.browser", "com.sec.android.app.sbrowser",
            "com.duckduckgo.mobile.android", "com.vivaldi.browser"
        )
        if (currentForegroundPackage() !in browsers) return ""
        val domainPattern = Regex(
            """^(?:https?://)?((?:[a-z0-9-]+\.)+[a-z]{2,})(?:[/:?#].*)?$""",
            RegexOption.IGNORE_CASE
        )
        var fallback = ""
        fun scan(node: AccessibilityNodeInfo?, depth: Int) {
            if (node == null || depth > 14) return
            val resId = node.viewIdResourceName?.lowercase() ?: ""
            val text = node.text?.toString()?.trim() ?: ""
            if (text.isNotEmpty()) {
                val match = domainPattern.matchEntire(text)
                if (match != null) {
                    val domain = match.groupValues[1].lowercase()
                    if (resId.contains("url") || resId.contains("address") ||
                        resId.contains("omnibox") || resId.contains("location")
                    ) {
                        fallback = domain
                        return
                    }
                    if (fallback.isEmpty()) fallback = domain
                }
            }
            for (i in 0 until node.childCount) scan(node.getChild(i), depth + 1)
        }
        for (root in collectWindowRoots()) scan(root, 0)
        return fallback
    }

    /**
     * Fill a credential into the focused (or first suitable) editable
     * field. The secret arrives from CredentialVault natively and is
     * NEVER returned in the callback — only ok/error. Refuses
     * OTP/PIN/CVV/transaction fields: locker is login-only.
     */
    fun fillCredentialField(
        secret: String,
        field: String,
        callback: (Boolean, String?) -> Unit
    ) {
        val dangerous = Regex(
            """\b(otp|one[- ]time|upi\s*pin|mpin|cvv|transaction|payment\s*pin|atm\s*pin)\b""",
            RegexOption.IGNORE_CASE
        )
        fun nodeLabel(node: AccessibilityNodeInfo): String = listOfNotNull(
            node.hintText?.toString(),
            node.contentDescription?.toString(),
            node.viewIdResourceName
        ).joinToString(" ")

        fun suitable(node: AccessibilityNodeInfo): Boolean {
            if (!node.isEditable || !node.isVisibleToUser || !node.isEnabled) {
                return false
            }
            if (dangerous.containsMatchIn(nodeLabel(node))) return false
            return when (field) {
                "password" -> node.isPassword
                "username" -> !node.isPassword
                "totp" -> true
                else -> false
            }
        }

        fun findSuitable(node: AccessibilityNodeInfo?, depth: Int): AccessibilityNodeInfo? {
            if (node == null || depth > 16) return null
            if (suitable(node)) return node
            for (i in 0 until node.childCount) {
                findSuitable(node.getChild(i), depth + 1)?.let { return it }
            }
            return null
        }

        var target: AccessibilityNodeInfo? = null
        val focused = rootInActiveWindow
            ?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        if (focused != null && suitable(focused)) {
            target = focused
        } else {
            for (root in collectWindowRoots()) {
                target = findSuitable(root, 0)
                if (target != null) break
            }
        }
        if (target == null) {
            callback(
                false,
                "Login wala field nahi mila. Pehle username/password field par tap karo"
            )
            return
        }
        if (dangerous.containsMatchIn(nodeLabel(target))) {
            callback(false, "Ye OTP/PIN wala field hai, locker yahan fill nahi karta")
            return
        }

        target.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
        target.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        val args = Bundle().apply {
            putCharSequence(
                AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,
                secret
            )
        }
        var ok = target.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
        if (!ok) {
            // Clipboard paste fallback, cleared right after.
            val clipboard =
                getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            clipboard.setPrimaryClip(ClipData.newPlainText("rose_credential", secret))
            ok = target.performAction(AccessibilityNodeInfo.ACTION_PASTE)
            mainHandler.postDelayed({
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        clipboard.clearPrimaryClip()
                    } else {
                        clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                    }
                } catch (_: Throwable) {
                }
            }, 1500L)
        }
        callback(ok, if (ok) null else "Field me fill nahi ho paya")
    }

    fun performGlobalKey(action: String): Boolean {
        val code = when (action.lowercase()) {
            "back" -> GLOBAL_ACTION_BACK
            "home" -> GLOBAL_ACTION_HOME
            "recents", "recent", "overview" -> GLOBAL_ACTION_RECENTS
            "notifications", "notification_shade" -> GLOBAL_ACTION_NOTIFICATIONS
            "quick_settings" -> GLOBAL_ACTION_QUICK_SETTINGS
            "power", "power_dialog" -> GLOBAL_ACTION_POWER_DIALOG
            "lock", "lock_screen" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) GLOBAL_ACTION_LOCK_SCREEN else return false
            "screenshot", "take_screenshot" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) GLOBAL_ACTION_TAKE_SCREENSHOT else return false
            else -> return false
        }
        return performGlobalAction(code)
    }

    private fun tryNodeClick(node: AccessibilityNodeInfo): Boolean {
        var cur: AccessibilityNodeInfo? = node
        var depth = 0
        while (cur != null && depth < 5) {
            if (cur.isClickable) {
                if (cur.performAction(AccessibilityNodeInfo.ACTION_CLICK)) return true
            }
            cur = cur.parent
            depth++
        }
        return false
    }

    private fun findLiveNodeMatching(record: ScreenElementRecord): AccessibilityNodeInfo? {
        for (root in collectWindowRoots()) {
            val found = searchNodeRecursive(root, record)
            if (found != null) return found
        }
        return null
    }

    private fun searchNodeRecursive(node: AccessibilityNodeInfo?, target: ScreenElementRecord): AccessibilityNodeInfo? {
        if (node == null) return null
        val rect = Rect()
        node.getBoundsInScreen(rect)
        val cx = (rect.left + rect.right) / 2
        val cy = (rect.top + rect.bottom) / 2
        if (kotlin.math.abs(cx - target.centerX) <= 6 &&
            kotlin.math.abs(cy - target.centerY) <= 6 &&
            node.className?.toString()?.substringAfterLast('.') == target.className
        ) {
            return node
        }
        for (i in 0 until node.childCount) {
            val found = searchNodeRecursive(node.getChild(i), target)
            if (found != null) return found
        }
        return null
    }

    private fun findFirstEditableNode(node: AccessibilityNodeInfo?): AccessibilityNodeInfo? {
        if (node == null) return null
        if (node.isEditable && node.isVisibleToUser) return node
        for (i in 0 until node.childCount) {
            val found = findFirstEditableNode(node.getChild(i))
            if (found != null) return found
        }
        return null
    }

    private fun dispatchSingleGesture(
        stroke: GestureDescription.StrokeDescription,
        callback: (Boolean, String?) -> Unit
    ) {
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        dispatchGestureWithCallback(gesture, callback)
    }

    private fun dispatchGestureWithCallback(
        gesture: GestureDescription,
        callback: (Boolean, String?) -> Unit
    ) {
        val dispatched = dispatchGesture(
            gesture,
            object : GestureResultCallback() {
                override fun onCompleted(gestureDescription: GestureDescription?) {
                    callback(true, null)
                }

                override fun onCancelled(gestureDescription: GestureDescription?) {
                    callback(false, "Gesture cancelled by system")
                }
            },
            mainHandler
        )
        if (!dispatched) {
            callback(false, "dispatchGesture returned false")
        }
    }
}
