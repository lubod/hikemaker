package io.github.lubod.ahoypeaks

import android.hardware.camera2.CameraCharacteristics
import androidx.activity.ComponentActivity
import androidx.annotation.OptIn
import androidx.camera.camera2.interop.Camera2CameraInfo
import androidx.camera.camera2.interop.ExperimentalCamera2Interop
import androidx.camera.core.CameraSelector
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import kotlin.math.abs

/** The picture of the back camera and the angle it shows. */
class Camera(private val activity: ComponentActivity, private val screen: PreviewView) {
    private var camera: androidx.camera.core.Camera? = null
    private var provider: ProcessCameraProvider? = null
    private var preview: Preview? = null
    private var focal = 0.0 // in pixels of the sensor
    private var arrayWidth = 0
    private var arrayHeight = 0
    /** What the user has added by pinching the outline while laying it over the mountains. */
    var correction = 1.0

    /** True also while the camera is only starting. */
    var on = false
        private set

    fun start(onFailure: () -> Unit) {
        on = true
        val asked = ProcessCameraProvider.getInstance(activity)
        asked.addListener({
            if (!on) return@addListener // stopped in the meantime
            runCatching { bind(asked.get()) }.onFailure {
                android.util.Log.w("AhoyPeaks", "No camera", it)
                on = false
                onFailure()
            }
        }, ContextCompat.getMainExecutor(activity))
    }

    /** The map does not need the camera, which takes the most of the battery. */
    fun stop() {
        on = false
        provider?.unbindAll()
        camera = null
        preview = null
    }

    @OptIn(ExperimentalCamera2Interop::class)
    private fun bind(provider: ProcessCameraProvider) {
        // The 4:3 picture is the whole sensor; stabilisation would cut and move it
        val use = Preview.Builder()
            .setResolutionSelector(ResolutionSelector.Builder().setAspectRatioStrategy(AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY).build())
            .setPreviewStabilizationEnabled(false)
            .build()
        this.provider = provider
        provider.unbindAll()
        val bound = provider.bindToLifecycle(activity, CameraSelector.DEFAULT_BACK_CAMERA, use)
        use.surfaceProvider = screen.surfaceProvider
        val info = Camera2CameraInfo.from(bound.cameraInfo)
        val size = info.getCameraCharacteristic(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)!!
        val pixels = info.getCameraCharacteristic(CameraCharacteristics.SENSOR_INFO_PIXEL_ARRAY_SIZE)!!
        val active = info.getCameraCharacteristic(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)!!
        val millimetres = info.getCameraCharacteristic(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)!!.first()
        focal = millimetres.toDouble() / size.width * pixels.width
        // Some phones also say what was measured in the factory
        val measured = info.getCameraCharacteristic(CameraCharacteristics.LENS_INTRINSIC_CALIBRATION)?.firstOrNull()?.toDouble()
        if (measured != null && abs(measured / focal - 1) < 0.08) focal = measured
        arrayWidth = active.width()
        arrayHeight = active.height()
        camera = bound
        preview = use
    }

    /** Focal length in pixels of the screen, 0 without a camera. */
    fun focalInView(): Double {
        val bound = camera ?: return 0.0
        val zoom = bound.cameraInfo.zoomState.value?.zoomRatio ?: 1f
        val picture = preview?.resolutionInfo?.resolution
        val aspect = if (picture == null) 4.0 / 3 else maxOf(picture.width, picture.height).toDouble() / minOf(picture.width, picture.height)
        return Lens.inView(focal, arrayWidth, arrayHeight, aspect, screen.width, screen.height) * zoom * correction
    }

    fun zoom(factor: Float) {
        val state = camera?.cameraInfo?.zoomState?.value ?: return
        camera?.cameraControl?.setZoomRatio((state.zoomRatio * factor).coerceIn(1f, minOf(8f, state.maxZoomRatio)))
    }

    /** The screen has been turned. */
    fun turned(rotation: Int) {
        preview?.targetRotation = rotation
    }
}
