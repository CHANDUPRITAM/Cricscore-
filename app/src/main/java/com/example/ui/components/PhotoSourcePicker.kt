package com.example.ui.components

import android.graphics.Bitmap
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import java.io.File

/**
 * Drop-in replacement for the gallery-only photo picker.
 * Call sites keep using `picker.launch(PickVisualMediaRequest(...))`; instead of opening the
 * gallery directly, it asks "Camera or Gallery?" and returns the chosen image as a Uri.
 */
class PhotoSourcePicker internal constructor(private val onShow: () -> Unit) {
    fun launch(@Suppress("UNUSED_PARAMETER") request: PickVisualMediaRequest) {
        onShow()
    }
}

@Composable
fun rememberPhotoSourcePicker(onResult: (Uri?) -> Unit): PhotoSourcePicker {
    val context = LocalContext.current
    var showChooser by remember { mutableStateOf(false) }
    val currentOnResult by rememberUpdatedState(onResult)

    val galleryLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickVisualMedia()
    ) { uri ->
        currentOnResult(uri)
    }

    val cameraLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.TakePicturePreview()
    ) { bitmap: Bitmap? ->
        if (bitmap != null) {
            val file = File(context.cacheDir, "cam_${System.currentTimeMillis()}.jpg")
            val saved = try {
                file.outputStream().use { out ->
                    bitmap.compress(Bitmap.CompressFormat.JPEG, 92, out)
                }
            } catch (e: Exception) {
                false
            }
            if (saved) {
                currentOnResult(Uri.fromFile(file))
            } else {
                Toast.makeText(context, "Could not save camera photo", Toast.LENGTH_SHORT).show()
            }
        }
    }

    if (showChooser) {
        AlertDialog(
            onDismissRequest = { showChooser = false },
            title = { Text("Select Photo") },
            text = { Text("Take a new photo with the camera or choose one from the gallery.") },
            confirmButton = {
                TextButton(
                    onClick = {
                        showChooser = false
                        try {
                            cameraLauncher.launch(null)
                        } catch (e: Exception) {
                            Toast.makeText(context, "Camera is not available on this device", Toast.LENGTH_SHORT).show()
                        }
                    }
                ) {
                    Text("Camera")
                }
            },
            dismissButton = {
                TextButton(
                    onClick = {
                        showChooser = false
                        galleryLauncher.launch(
                            PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)
                        )
                    }
                ) {
                    Text("Gallery")
                }
            }
        )
    }

    return remember { PhotoSourcePicker { showChooser = true } }
}
