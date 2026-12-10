package com.gema.gema_agent

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.Rect
import android.graphics.YuvImage
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.Image
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import java.io.ByteArrayOutputStream
import java.util.concurrent.atomic.AtomicBoolean

class LiveCameraStreamer(
    private val context: Context,
    private val onJpegFrame: (ByteArray) -> Unit
) {
    private val running = AtomicBoolean(false)
    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var imageReader: ImageReader? = null
    private var sensorOrientation: Int = 90
    private var isFront: Boolean = false
    @Volatile
    private var lastFrameMs: Long = 0L

    fun isRunning(): Boolean = running.get()

    @SuppressLint("MissingPermission")
    fun start(facing: String = "back", callback: (Boolean, String?) -> Unit) {
        stop()
        val cm = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val wantFront = facing.lowercase() == "front"
        isFront = wantFront

        val camId = try {
            cm.cameraIdList.firstOrNull { id ->
                val lens = cm.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING)
                if (wantFront) lens == CameraCharacteristics.LENS_FACING_FRONT
                else lens == CameraCharacteristics.LENS_FACING_BACK
            } ?: cm.cameraIdList.firstOrNull()
        } catch (t: Throwable) {
            callback(false, t.message)
            return
        }

        if (camId == null) {
            callback(false, "No camera available on device")
            return
        }

        try {
            val chars = cm.getCameraCharacteristics(camId)
            sensorOrientation = chars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90
        } catch (_: Throwable) {
            sensorOrientation = 90
        }

        val ht = HandlerThread("RoseCameraThread").apply { start() }
        val h = Handler(ht.looper)
        thread = ht
        handler = h
        running.set(true)
        lastFrameMs = 0L

        val reader = ImageReader.newInstance(640, 480, ImageFormat.YUV_420_888, 2)
        imageReader = reader
        reader.setOnImageAvailableListener({ r ->
            val img = try {
                r.acquireLatestImage()
            } catch (_: Throwable) {
                null
            } ?: return@setOnImageAvailableListener

            try {
                if (!running.get()) return@setOnImageAvailableListener
                val now = System.currentTimeMillis()
                if (now - lastFrameMs < 1100L) return@setOnImageAvailableListener
                lastFrameMs = now

                val jpeg = yuvToUprightJpeg(img, sensorOrientation, isFront, maxWidth = 640, quality = 58)
                if (jpeg != null && jpeg.isNotEmpty()) {
                    onJpegFrame(jpeg)
                }
            } catch (_: Throwable) {
            } finally {
                try {
                    img.close()
                } catch (_: Throwable) {
                }
            }
        }, h)

        try {
            cm.openCamera(
                camId,
                object : CameraDevice.StateCallback() {
                    override fun onOpened(camera: CameraDevice) {
                        if (!running.get()) {
                            camera.close()
                            return
                        }
                        cameraDevice = camera
                        createSession(camera, reader.surface, h, callback)
                    }

                    override fun onDisconnected(camera: CameraDevice) {
                        camera.close()
                        stop()
                    }

                    override fun onError(camera: CameraDevice, error: Int) {
                        camera.close()
                        stop()
                        callback(false, "Camera error code $error")
                    }
                },
                h
            )
        } catch (t: Throwable) {
            stop()
            callback(false, t.message ?: "Failed to open camera")
        }
    }

    private fun createSession(
        camera: CameraDevice,
        surface: Surface,
        h: Handler,
        callback: (Boolean, String?) -> Unit
    ) {
        try {
            @Suppress("DEPRECATION")
            camera.createCaptureSession(
                listOf(surface),
                object : CameraCaptureSession.StateCallback() {
                    override fun onConfigured(session: CameraCaptureSession) {
                        if (!running.get()) {
                            session.close()
                            return
                        }
                        captureSession = session
                        try {
                            val req = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                                addTarget(surface)
                                set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                                set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
                            }
                            session.setRepeatingRequest(req.build(), null, h)
                            callback(true, null)
                        } catch (t: Throwable) {
                            callback(false, t.message)
                        }
                    }

                    override fun onConfigureFailed(session: CameraCaptureSession) {
                        callback(false, "Camera session configuration failed")
                    }
                },
                h
            )
        } catch (t: Throwable) {
            callback(false, t.message)
        }
    }

    fun stop() {
        running.set(false)
        try {
            captureSession?.close()
        } catch (_: Throwable) {
        }
        captureSession = null
        try {
            cameraDevice?.close()
        } catch (_: Throwable) {
        }
        cameraDevice = null
        try {
            imageReader?.close()
        } catch (_: Throwable) {
        }
        imageReader = null
        try {
            thread?.quitSafely()
        } catch (_: Throwable) {
        }
        thread = null
        handler = null
    }

    private fun yuvToUprightJpeg(
        image: Image,
        rotationDeg: Int,
        mirror: Boolean,
        maxWidth: Int,
        quality: Int
    ): ByteArray? {
        val w = image.width
        val h = image.height
        val yPlane = image.planes[0]
        val uPlane = image.planes[1]
        val vPlane = image.planes[2]

        val nv21 = ByteArray(w * h * 3 / 2)
        val yBuf = yPlane.buffer
        val uBuf = uPlane.buffer
        val vBuf = vPlane.buffer

        val yRowStride = yPlane.rowStride
        var pos = 0
        for (row in 0 until h) {
            yBuf.position(row * yRowStride)
            yBuf.get(nv21, pos, w)
            pos += w
        }

        val chromaRowStride = uPlane.rowStride
        val chromaPixelStride = uPlane.pixelStride
        val halfH = h / 2
        val halfW = w / 2
        for (row in 0 until halfH) {
            for (col in 0 until halfW) {
                val vuIdx = row * chromaRowStride + col * chromaPixelStride
                nv21[pos++] = vBuf.get(vuIdx)
                nv21[pos++] = uBuf.get(vuIdx)
            }
        }

        val yuvImg = YuvImage(nv21, ImageFormat.NV21, w, h, null)
        val rawJpeg = ByteArrayOutputStream()
        yuvImg.compressToJpeg(Rect(0, 0, w, h), 75, rawJpeg)
        val rawBytes = rawJpeg.toByteArray()

        val bmp = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size) ?: return null
        val matrix = Matrix().apply {
            postRotate(rotationDeg.toFloat())
            if (mirror) postScale(-1f, 1f)
        }
        val rotated = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, matrix, true)
        if (rotated != bmp) bmp.recycle()

        val finalBmp = if (rotated.width > maxWidth) {
            val ratio = maxWidth.toFloat() / rotated.width.toFloat()
            val th = (rotated.height * ratio).toInt().coerceAtLeast(1)
            Bitmap.createScaledBitmap(rotated, maxWidth, th, true).also { rotated.recycle() }
        } else rotated

        val out = ByteArrayOutputStream()
        finalBmp.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(30, 90), out)
        finalBmp.recycle()
        return out.toByteArray()
    }
}
