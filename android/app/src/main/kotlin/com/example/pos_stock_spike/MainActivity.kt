package com.example.pos_stock_spike

import android.app.DownloadManager
import android.content.Context
import android.net.Uri
import android.os.Environment
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

// FlutterFragmentActivity (no FlutterActivity) porque local_auth necesita un
// FragmentActivity para mostrar el prompt biométrico nativo de Android.
class MainActivity : FlutterFragmentActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "stock_ventas/descargas")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "iniciar" -> result.success(
                            iniciar(call.argument<String>("url")!!, call.argument<String>("nombre")!!)
                        )
                        "estado" -> result.success(estado(call.argument<Number>("id")!!.toLong()))
                        "cancelar" -> {
                            descargas().remove(call.argument<Number>("id")!!.toLong())
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("descarga", e.message, null)
                }
            }
    }

    private fun descargas() = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager

    /**
     * Le pasa la descarga al gestor de descargas de Android: sigue aunque se
     * cierre la app, espera si se corta la red y retoma desde donde quedó.
     * Guarda en la carpeta propia de la app (no pide permisos).
     */
    private fun iniciar(url: String, nombre: String): Long {
        val carpeta = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
        // Si quedó un archivo viejo con el mismo nombre, Android le agregaría "-1".
        File(carpeta, nombre).delete()
        val pedido = DownloadManager.Request(Uri.parse(url))
            .setTitle("Stock y Ventas")
            .setDescription("Descargando actualización")
            .setMimeType("application/vnd.android.package-archive")
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE)
            .setAllowedOverMetered(true)
            .setAllowedOverRoaming(true)
            .setDestinationInExternalFilesDir(this, Environment.DIRECTORY_DOWNLOADS, nombre)
        return descargas().enqueue(pedido)
    }

    private fun estado(id: Long): Map<String, Any?> {
        descargas().query(DownloadManager.Query().setFilterById(id)).use { c ->
            if (!c.moveToFirst()) return mapOf("estado" to "no_existe")
            fun long(col: String) = c.getLong(c.getColumnIndexOrThrow(col))
            val estado = when (c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))) {
                DownloadManager.STATUS_SUCCESSFUL -> "listo"
                DownloadManager.STATUS_FAILED -> "fallo"
                DownloadManager.STATUS_PAUSED -> "esperando" // sin red o reintentando
                else -> "descargando" // pendiente o corriendo
            }
            val uri = c.getString(c.getColumnIndexOrThrow(DownloadManager.COLUMN_LOCAL_URI))
            return mapOf(
                "estado" to estado,
                "recibidos" to long(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR),
                "total" to long(DownloadManager.COLUMN_TOTAL_SIZE_BYTES),
                "razon" to long(DownloadManager.COLUMN_REASON),
                "ruta" to uri?.let { Uri.parse(it).path },
            )
        }
    }
}
