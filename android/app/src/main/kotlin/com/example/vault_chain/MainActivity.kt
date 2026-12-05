package com.example.vault_chain

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

/// local_auth 的 BiometricPrompt 需要 FragmentActivity；
/// 另提供系统级动作：转移完成后卸载本应用、离线安装本地 APK。
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vault_chain/wipe")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "uninstall" -> {
                        val intent = Intent(Intent.ACTION_DELETE)
                        intent.data = Uri.parse("package:$packageName")
                        startActivity(intent)
                        result.success(true)
                    }
                    "canInstallApks" -> {
                        result.success(packageManager.canRequestPackageInstalls())
                    }
                    "requestInstallPermission" -> {
                        val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
                        intent.data = Uri.parse("package:$packageName")
                        startActivity(intent)
                        result.success(true)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("BAD_PATH", "未提供 APK 路径", null)
                        } else {
                            installApk(path, result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /// 安装前核对：新 APK 的签名证书必须与当前已安装版本一致，防止被替换为其它包。
    private fun installApk(path: String, result: MethodChannel.Result) {
        val file = File(path)
        if (!file.exists()) {
            result.error("FILE_MISSING", "APK 文件不存在", null)
            return
        }
        val pm = packageManager
        val own = try {
            pm.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                .signingInfo?.apkContentsSigners?.map { digest(it.toByteArray()) }?.toSet().orEmpty()
        } catch (e: Exception) {
            emptySet()
        }
        val archive = try {
            pm.getPackageArchiveInfo(path, PackageManager.GET_SIGNING_CERTIFICATES)
        } catch (e: Exception) {
            null
        }
        val incoming = archive?.signingInfo?.apkContentsSigners
            ?.map { digest(it.toByteArray()) }?.toSet().orEmpty()
        if (own.isEmpty() || incoming.isEmpty() || own != incoming) {
            result.error("SIGNATURE_MISMATCH", "APK 签名与当前安装版本不一致，已拒绝安装", null)
            return
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        val intent = Intent(Intent.ACTION_VIEW)
        intent.setDataAndType(uri, "application/vnd.android.package-archive")
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
        result.success(true)
    }

    private fun digest(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
}
