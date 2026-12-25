package `in`.abhijithvijayan.opendash

import `in`.abhijithvijayan.opendash.link.LinkContract
import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import opendash.reads.PlatformReadsApi
import opendash.reads.PlatformReadsApiRegistrar
import java.io.File
import java.io.FileInputStream
import java.net.HttpURLConnection
import java.net.URL
import okhttp3.HttpUrl.Companion.toHttpUrl
import java.security.MessageDigest
import org.json.JSONArray
import org.json.JSONObject
import `in`.abhijithvijayan.opendash.helper.HelperContract

class PlatformPlugin private constructor(
    val activity: Activity,
    private val channel: MethodChannel
) : MethodChannel.MethodCallHandler, PlatformReadsApi {
    /// The package-change receiver for app icons, while this engine lives.
    var packages: android.content.BroadcastReceiver? = null


    companion object {
        /// The host the connection check asks at its address (`reachByAddress`).
        private const val DIRECT_HOST = "api.github.com"
        private const val MIRROR_HOST = "opendash-releases.abhijithvijayan.workers.dev"
        private const val LARGE_PATH = "/repos/abhijithvijayan/opendash/releases?per_page=30"
        private val STOCK_PREFIXES = listOf("com.olaelectric", "com.ola.", "com.android.hmiserverapp")

        /// Read for the scooter survey, and nothing else is: what the head
        /// unit is and which build it runs. No serial number, no radio or
        /// SIM identifier, no time zone.
        private val SURVEY_PROPS = listOf(
            "ro.product.brand", "ro.product.name", "ro.product.device", "ro.product.board", "ro.board.platform",
            "ro.hardware", "ro.boot.hardware.revision", "ro.bootloader", "ro.product.cpu.abi",
            "ro.build.flavor", "ro.build.type", "ro.build.tags", "ro.build.version.incremental",
            "ro.build.version.release", "ro.build.version.sdk", "ro.build.version.security_patch",
            "ro.build.date.utc", "ro.vendor.build.date.utc", "ro.vendor.build.version.incremental",
            "ro.sf.lcd_density", "gsm.version.baseband",
        )
        /// Switched to `serv` by some mods: Diagnostics says so.
        /// Read, never written.
        private const val SCOOTER_MODE = "persist.ola.security.scootermode"
        private const val CHANNEL = "in.abhijithvijayan.opendash.platform"
        private const val FETCH_TEXT_CAP = 1L shl 20
        /// A theme pack is at most 3 MB (`PackCore.maxBytes`); nothing
        /// fetched as bytes is larger.
        private const val FETCH_BYTES_CAP = 4L shl 20

        // Both: on Android 9 and 10 an APK file read with the newer flag
        // alone can come back with no signing info.
        @Suppress("DEPRECATION")
        private const val SIGNER_FLAGS = PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES

        private val direct = java.util.WeakHashMap<FlutterEngine, PlatformPlugin>()

        /// The direct reads are kept in a process-wide table, which would
        /// otherwise hold a finished activity through its plugin.
        fun unregister(engine: FlutterEngine) {
            direct.remove(engine)?.let {
                PlatformReadsApiRegistrar().unregister(it, engine)
                AppIcons.unwatch(it.activity, it.packages)
                it.packages = null
            }
        }

        /// Downloaded APKs are referred to only from the Dart side of the
        /// engine that fetched them. A new engine starts with none, so what
        /// is in the folder then is left from an earlier one (an update that
        /// went in, an app installed) and is deleted, before Dart runs.
        /// The helper copies of [SelfUpdate] and [HelperBridge] are written
        /// into an install session and deleted; one is left only by a kill
        /// in between, and goes here once it is an hour old.
        private fun clearApks(activity: Activity) {
            val old = System.currentTimeMillis() - 60 * 60_000L
            val stray = listOf("update-helper", "helper").flatMap { File(activity.cacheDir, it).listFiles().orEmpty().asList() }
                .filter { it.lastModified() < old }
            deleteAll(File(activity.cacheDir, "apks").listFiles().orEmpty().asList() + stray, "apks_cleared")
            // The shared folder can wait on the storage service: not on this thread.
            val context = activity.applicationContext
            Thread { runCatching { deleteAll(CompanionInbox.stale(context), "inbox_cleared") } }.start()
        }

        private fun deleteAll(files: List<File>, event: String) {
            if (files.isEmpty()) return
            val bytes = files.sumOf { it.length() }
            val deleted = files.count { it.delete() }
            Analytics.log("platform", event, mapOf("files" to deleted, "bytes" to bytes))
        }

        fun register(activity: Activity, engine: FlutterEngine) {
            val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            val plugin = PlatformPlugin(activity, channel)
            channel.setMethodCallHandler(plugin)
            PlatformReadsApiRegistrar().register(plugin, engine)
            direct[engine] = plugin
            plugin.packages = AppIcons.watch(activity, engine.dartExecutor.binaryMessenger)
            Analytics.attach(channel)
            clearApks(activity)
            Net.watch(activity)
            CellFirewall.startIfEnabled(activity)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "cellFirewallStatus" -> result.success(CellFirewall.status(activity))
            "cellFirewallSetEnabled" -> {
                try {
                    result.success(CellFirewall.setEnabled(activity, call.arguments as Boolean))
                } catch (e: RuntimeException) {
                    result.error("cell_firewall", "Could not change the setting", null)
                }
            }
            // Dart's DiagnosticsAbsent already knows: nothing is sent.
            "cellFirewallAbsent" -> {
                CellFirewall.markAbsent(activity)
                result.success(CellFirewall.status(activity))
            }
            "isInstalled" -> result.success(isInstalled(call.arguments as String))
            "launchApp" -> launchApp(call.arguments as String, result)
            "appState" -> result.success(appState(call.arguments as String))
            "openHomeSettings" -> openHomeSettings(result)
            "isDefaultHome" -> result.success(isDefaultHome())
            "installApk" -> installApk(call.arguments as String, result)
            "canInstallApks" -> result.success(canInstallApks())
            "openInstallPermissionSettings" -> openInstallPermissionSettings(result)
            "canDrawOverlays" -> result.success(canDrawOverlays())
            "openOverlayPermissionSettings" -> openSettingsFor(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, result)
            "openHotspotSettings" -> openInOurTask(
                result,
                Intent().setClassName("com.android.settings", "com.android.settings.TetherSettings"),
                Intent(Settings.ACTION_WIRELESS_SETTINGS),
            )
            // On or off from the status bar's hotspot icon (`Hotspot`).
            "setHotspot" -> Hotspot.set(activity, call.arguments as Boolean) { result.success(it) }
            // "Modify system settings" for OpenDash: what lets [Hotspot] switch.
            "openWriteSettings" -> openInOurTask(
                result,
                Intent(Settings.ACTION_MANAGE_WRITE_SETTINGS, Uri.parse("package:${activity.packageName}")),
            )
            "openNotificationAccessSettings" -> openInOurTask(result, Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
            // App info of a withdrawn app, for its Uninstall button: in our
            // task like the pages above, so Back comes to the dashboard.
            "openAppInfo" -> openInOurTask(
                result,
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${call.arguments as String}")),
            )
            // Android's uninstall dialog, for going back from a bad version
            // of an app (REQUEST_DELETE_PACKAGES): in our task, so it returns
            // to the dashboard.
            "requestUninstall" -> openInOurTask(
                result,
                Intent(Intent.ACTION_DELETE, Uri.parse("package:${call.arguments as String}")),
            )
            // Android 10's Wi-Fi panel: networks, their password prompt and
            // nothing else of Android Settings (opened on the Gen 1 head unit
            // with `am start -a android.settings.panel.action.WIFI`).
            // Every app with a launcher or home screen entry, for Apps to
            // sort (lib/state/outside_apps.dart). Read only: which are
            // trusted, warned about or listed is decided in Dart.
            "launchableApps" -> Thread {
                val apps = launchableApps()
                activity.runOnUiThread { result.success(apps) }
            }.start()
            "recentApps" -> Thread {
                val read = RecentApps.read(activity)
                activity.runOnUiThread { result.success(read) }
            }.start()
            "closeApp" -> result.success(RecentApps.close(activity, call.arguments as String))
            "appIconSized" -> AppIcons.load(activity, call.arguments as String, AppIcons.pixelsFor(88f, panelWidth())) { result.success(it) }
            "scooterMode" -> result.success(systemProp(SCOOTER_MODE))
            "readTechPackConfig" -> Thread {
                @Suppress("UNCHECKED_CAST")
                val paths = (call.arguments as? List<String>) ?: TechPackFile.PATHS
                val answer = TechPackFile.readDevice(paths)
                activity.runOnUiThread { result.success(answer) }
            }.start()
            "openWifiPanel" ->
                if (call.argument<Boolean>("fullPage") == true) openInOurTask(result, Intent(Settings.ACTION_WIFI_SETTINGS))
                else if (Build.VERSION.SDK_INT >= 29) openInOurTask(result, Intent(Settings.Panel.ACTION_WIFI)) else result.success(false)
            "openBluetoothSettings" -> openInOurTask(result, Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
            "openUsageAccessSettings" -> openInOurTask(result, Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
            "openAccessibilitySettings" -> openInOurTask(result, Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            // OpenDash's own Back service, else the helper's (which carries
            // it: the rider never switches ours on then).
            "islandBack" -> result.success(IslandBackService.back() || HelperBridge.back())
            "installHelper" -> HelperBridge.installBundled(activity) { result.success(it) }
            "requestWifiNameAccess" -> (activity as? MainActivity)?.requestWifiNameAccess { result.success(it) } ?: result.success(false)
            "dismissWifiNameAccess" -> {
                (activity as? MainActivity)?.dismissWifiNameAccess()
                result.success(true)
            }
            "foregroundPackage" -> result.success(foregroundPackage())
            "hasNotificationAccess" -> result.success(hasNotificationAccess())
            "keyboardTheme" -> result.success(
                try {
                    activity.sendBroadcast(
                        Intent("com.android.inputmethod.latin.DARKMODE_ENABLED").putExtra("isDarkModeEnabled", call.arguments == true),
                    )
                    true
                } catch (e: Exception) {
                    false
                },
            )
            "bringToFront" -> result.success(
                try {
                    ReturnOverlay.bringToFront(activity)
                    true
                } catch (e: Exception) {
                    false
                },
            )
            "downloadFile" -> {
                val url = call.argument<String>("url")!!
                val filename = call.argument<String>("filename")!!
                downloadFile(
                    url,
                    filename,
                    call.argument<String>("version").orEmpty(),
                    call.argument<String>("asset").orEmpty(),
                    Via.of(call.argument<String>("base"), call.argument<String>("cert")),
                    result,
                )
            }
            "selfUpdateCheck" -> {
                val repo = call.argument<String>("repo")!!
                val etag = call.argument<String>("etag")
                val beta = call.argument<Boolean>("beta") == true
                val base = call.argument<String>("base") ?: SelfUpdate.GITHUB_API
                val cert = call.argument<String>("cert")
                // OpenDash's own release file, or a part's: a plain file name.
                val file = call.argument<String>("file")?.takeIf { SelfUpdate.isReleaseFile(it) } ?: SelfUpdate.RELEASE_FILE
                Thread {
                    val answer = SelfUpdate.check(repo, etag, beta, base, cert, file)
                    activity.runOnUiThread { result.success(answer) }
                }.start()
            }
            "fetchText" -> {
                val url = call.argument<String>("url")!!
                val etag = call.argument<String>("etag")
                val cert = call.argument<String>("cert")
                val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
                Thread {
                    val answer = fetchText(url, etag, cert, headers)
                    activity.runOnUiThread { result.success(answer) }
                }.start()
            }
            "fetchBytes" -> {
                val url = call.argument<String>("url")!!
                val max = (call.argument<Int>("max") ?: 0).toLong().coerceIn(0, FETCH_BYTES_CAP)
                val cert = call.argument<String>("cert")
                Thread {
                    val answer = fetchBytes(url, max, cert)
                    activity.runOnUiThread { result.success(answer) }
                }.start()
            }
            "usagePing" -> {
                val url = call.argument<String>("url")!!
                val body = call.argument<String>("body")!!
                Thread {
                    val status = UsagePing.send(url, body)
                    activity.runOnUiThread { result.success(status) }
                }.start()
            }
            "linkConfigPost" -> {
                val url = call.argument<String>("url")!!
                val body = call.argument<String>("body")!!
                Thread {
                    val answer = LinkConfigFetch.post(url, body)
                    activity.runOnUiThread { result.success(answer) }
                }.start()
            }
            "usagePingStaged" -> {
                val url = call.argument<String>("url")!!
                val body = call.argument<String>("body")!!
                Thread {
                    val status = UsagePing.post(url, body)
                    activity.runOnUiThread { result.success(status) }
                }.start()
            }
            "selfUpdateDownload" -> downloadDirect(call.argument<String>("url")!!, SelfUpdate.APK_FILE, result, call.argument<String>("cert"))
            "partDownload" -> {
                val id = call.argument<String>("id").orEmpty()
                if (!SelfUpdate.isPartId(id)) result.success(null)
                else downloadDirect(call.argument<String>("url")!!, SelfUpdate.partFile(id), result, call.argument<String>("cert"))
            }
            "partInstalledVersion" -> result.success(PartInstall.installedVersion(activity.applicationContext, call.arguments as String))
            "partInstalledName" -> result.success(PartInstall.installedName(activity.applicationContext, call.arguments as String))
            "partInstall" -> PartInstall.install(
                activity.applicationContext,
                File(call.argument<String>("path")!!),
                call.argument<String>("package")!!,
            ) { result.success(it) }
            "linkConsent" -> result.success(LinkEngineBridge.consent)
            "linkAskConsent" -> result.success(LinkEngineBridge.askConsent(activity.applicationContext))
            "downloadProgress" -> result.success(downloadProgress(call.arguments as String))
            "fileSha256" -> {
                val file = File(call.arguments as String)
                Thread {
                    val sum = try {
                        SelfUpdate.sha256(file)
                    } catch (_: Exception) {
                        null
                    }
                    activity.runOnUiThread { result.success(sum) }
                }.start()
            }
            "deleteFile" -> result.success(
                // Only our own downloads.
                File(call.arguments as String).let { it.parentFile == File(activity.cacheDir, "apks") && it.delete() },
            )
            "selfUpdateInstall" -> {
                val file = File(call.argument<String>("path")!!)
                val to = (call.argument<Number>("build")!!).toLong()
                val withHelper = call.argument<Boolean>("helper") == true
                val parts = call.argument<Map<String, String>>("parts").orEmpty().map { (pkg, path) -> pkg to File(path) }
                Thread {
                    val error = SelfUpdate.install(activity.applicationContext, file, to, withHelper, parts)
                    activity.runOnUiThread { result.success(error) }
                }.start()
            }
            "companionPublish" -> {
                val json = call.arguments as String
                Thread {
                    val ok = CompanionInbox.publish(activity.applicationContext, json)
                    activity.runOnUiThread { result.success(ok) }
                }.start()
            }
            "companionIncomingRelease" -> Thread {
                val json = CompanionInbox.release(activity.applicationContext)
                activity.runOnUiThread { result.success(json) }
            }.start()
            "companionIncomingCopy" -> Thread {
                val path = CompanionInbox.copy(activity.applicationContext, (call.arguments as Number).toInt())
                activity.runOnUiThread { result.success(path) }
            }.start()
            "companionIncomingClear" -> Thread {
                val ok = CompanionInbox.clear(activity.applicationContext)
                activity.runOnUiThread { result.success(ok) }
            }.start()
            "lanUpdateBrowse" -> {
                LanUpdate.browse(activity.applicationContext, call.arguments == true)
                result.success(true)
            }
            "lanUpdateOffers" -> result.success(LanUpdate.offers())
            "lanUpdateFetch" -> {
                val host = call.argument<String>("host")!!
                val port = call.argument<Number>("port")!!.toInt()
                val build = call.argument<Number>("build")!!.toLong()
                val max = call.argument<Number>("max")!!.toLong()
                Thread {
                    val fetched = LanUpdate.fetch(activity.applicationContext, host, port, build, max)
                    activity.runOnUiThread { result.success(fetched) }
                }.start()
            }
            "companionUsagePending" -> Thread {
                val json = CompanionInbox.usagePending(activity.applicationContext)
                activity.runOnUiThread { result.success(json) }
            }.start()
            "companionUsagePendingClear" -> Thread {
                val ok = CompanionInbox.usagePendingClear(activity.applicationContext)
                activity.runOnUiThread { result.success(ok) }
            }.start()
            "companionThemePending" -> Thread {
                val json = CompanionInbox.themePending(activity.applicationContext)
                activity.runOnUiThread { result.success(json) }
            }.start()
            "companionThemePendingClear" -> Thread {
                val ok = CompanionInbox.themePendingClear(activity.applicationContext)
                activity.runOnUiThread { result.success(ok) }
            }.start()
            "companionChannelPending" -> Thread {
                val json = CompanionInbox.channelPending(activity.applicationContext)
                activity.runOnUiThread { result.success(json) }
            }.start()
            "companionChannelPendingClear" -> Thread {
                val ok = CompanionInbox.channelPendingClear(activity.applicationContext)
                activity.runOnUiThread { result.success(ok) }
            }.start()
            "companionTermsPending" -> Thread {
                val json = CompanionInbox.termsPending(activity.applicationContext)
                activity.runOnUiThread { result.success(json) }
            }.start()
            "companionTermsPendingClear" -> Thread {
                val ok = CompanionInbox.termsPendingClear(activity.applicationContext)
                activity.runOnUiThread { result.success(ok) }
            }.start()
            "companionNoticesPending" -> Thread {
                val json = CompanionInbox.noticesPending(activity.applicationContext)
                activity.runOnUiThread { result.success(json) }
            }.start()
            "companionNoticesPendingClear" -> Thread {
                val ok = CompanionInbox.noticesPendingClear(activity.applicationContext)
                activity.runOnUiThread { result.success(ok) }
            }.start()
            "companionNoticesHandledPublish" -> {
                val json = call.arguments as String
                Thread {
                    val ok = CompanionInbox.publishNoticesHandled(activity.applicationContext, json)
                    activity.runOnUiThread { result.success(ok) }
                }.start()
            }
            "companionLinkPending" -> Thread {
                val json = CompanionInbox.linkPending(activity.applicationContext)
                activity.runOnUiThread { result.success(json) }
            }.start()
            "companionLinkPendingClear" -> Thread {
                val ok = CompanionInbox.linkPendingClear(activity.applicationContext)
                activity.runOnUiThread { result.success(ok) }
            }.start()
            "linkStart" -> {
                LinkEngineBridge.start(activity.applicationContext, call.arguments as String)
                result.success(true)
            }
            "linkEngineInstalled" -> result.success(LinkEngineBridge.installed(activity.applicationContext))
            "linkCarrying" -> result.success(LinkEngineBridge.state == LinkContract.STATE_UP)
            "linkStatus" -> result.success(LinkEngineBridge.status())
            "smallGet" -> {
                val url = call.argument<String>("url").orEmpty()
                val cap = (call.argument<Int>("cap") ?: 0).coerceIn(16, 4096)
                if (!url.startsWith("https://")) result.success(null)
                else Thread {
                    val body = FlowProbe.small(url, cap)
                    activity.runOnUiThread { result.success(body) }
                }.start()
            }
            "flowProbe" -> {
                val names = call.argument<List<String>>("names").orEmpty()
                val urls = call.argument<List<String>>("urls").orEmpty()
                val cap = (call.argument<Int>("cap") ?: 0).coerceIn(1024, 512 * 1024)
                // Only https, and never more than a handful.
                val targets = names.zip(urls).filter { it.second.startsWith("https://") }.take(4)
                Thread {
                    val r = try {
                        FlowProbe.run(activity.applicationContext, targets, cap)
                    } catch (_: Exception) {
                        null
                    }
                    activity.runOnUiThread { result.success(r) }
                }.start()
            }
            "linkReach" -> result.success(LinkReach.read(activity.applicationContext))
            "linkReachClear" -> {
                // A link that stays up across the week's turn makes no new
                // event: what it is on now is where the new week starts.
                LinkReach.clear(activity.applicationContext, stillUp = LinkEngineBridge.state == LinkContract.STATE_UP)
                result.success(true)
            }
            "linkStop" -> {
                LinkEngineBridge.stop(activity.applicationContext)
                result.success(true)
            }
            "companionHandoffTake" -> result.success(CompanionQuery.takeHandoff())
            "updateRecord" -> result.success(updateRecord())
            "uiAlive" -> {
                UiWatchdog.alive(activity, call.arguments as? String ?: "")
                result.success(null)
            }
            "uiHangTake" -> result.success(UiWatchdog.take(activity))
            "restartSelf" -> {
                result.success(true)
                MemoryRestart.restart(activity, (call.arguments as? Number)?.toInt() ?: 0)
            }
            "memoryRestartTake" -> result.success(MemoryRestart.take(activity))
            "updateRecordClear" -> {
                if (call.arguments == "result") UpdateRecord.clearResult(activity) else UpdateRecord.clear(activity)
                result.success(true)
            }
            "cancelDownload" -> {
                downloads[call.arguments as String]?.cancel()
                result.success(true)
            }
            "apkInfo" -> result.success(
                packageFacts(activity.packageManager.getPackageArchiveInfo(call.arguments as String, SIGNER_FLAGS)),
            )
            "installedInfo" -> result.success(
                try {
                    packageFacts(activity.packageManager.getPackageInfo(call.arguments as String, SIGNER_FLAGS))
                } catch (_: PackageManager.NameNotFoundException) {
                    null
                },
            )
            "networkCheck" -> networkCheck(result)
            "appReleases" -> appReleases(
                call.argument<String>("url")!!,
                call.argument<String>("asset").orEmpty(),
                call.argument<Int>("count") ?: 15,
                Via.of(call.argument<String>("base"), call.argument<String>("cert")),
                result,
            )
            "externalFilesDir" -> result.success(externalFilesDir())
            "apkSpace" -> result.success(File(activity.cacheDir, "apks").apply { mkdirs() }.usableSpace)
            "deviceInfo" -> result.success(deviceInfo())
            "setChimeStream" -> result.success(setChimeStream((call.arguments as? Number)?.toInt()))
            "analyticsReady" -> {
                Analytics.ready()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    // Dart's boot-time force-stop skips when OpenDash is not the current
    // HOME launcher.
    override fun isDefaultHome(): Boolean {
        val homeIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        val info = activity.packageManager.resolveActivity(homeIntent, PackageManager.MATCH_DEFAULT_ONLY)
        return info?.activityInfo?.packageName == activity.packageName
    }

    override fun foregroundPackage(): String? = try {
        readForegroundPackage()
    } catch (e: Exception) {
        null
    }

    override fun updateRecord(): Map<String, Any?> = UpdateRecord.read(activity)

    // HHMIS puts the chime level on the notification stream and the motor
    // level on the alarm stream; what Android holds is what the rider hears.
    override fun soundStreams(): Map<String, Long> {
        val audio = activity.getSystemService(AudioManager::class.java) ?: return emptyMap()
        return mapOf(
            "chime" to audio.getStreamVolume(AudioManager.STREAM_NOTIFICATION).toLong(),
            "chime_max" to audio.getStreamMaxVolume(AudioManager.STREAM_NOTIFICATION).toLong(),
            "motor" to audio.getStreamVolume(AudioManager.STREAM_ALARM).toLong(),
            "motor_max" to audio.getStreamMaxVolume(AudioManager.STREAM_ALARM).toLong(),
        )
    }

    // Some builds store the chime level without moving the stream
    // (2026-12-06 rider log), so Dart sets it here. Flags 0: no volume
    // panel, no sound. Do Not Disturb refuses it with a SecurityException.
    private fun setChimeStream(level: Int?): Map<String, Any?> {
        val audio = activity.getSystemService(AudioManager::class.java)
            ?: return mapOf("ok" to false, "level" to null)
        val stream = AudioManager.STREAM_NOTIFICATION
        val ok = level != null && try {
            audio.setStreamVolume(stream, level.coerceIn(0, audio.getStreamMaxVolume(stream)), 0)
            true
        } catch (_: SecurityException) {
            false
        }
        return mapOf("ok" to ok, "level" to audio.getStreamVolume(stream))
    }

    // build_time_ms / elapsed_realtime_ms: Android starts a clock that was
    // never set at the firmware build date (ro.build.date.utc), so "wall -
    // build time <= uptime" is how Dart's TrustedClock tells a default
    // clock from a real one on any firmware.
    override fun deviceInfo(): Map<String, String> = ScreenFacts.of(activity) + mapOf(
                "model" to Build.MODEL,
                "release" to Build.VERSION.RELEASE,
                // Most preferred first: what an app with a build per
                // processor type is picked by.
                "abis" to Build.SUPPORTED_ABIS.joinToString(","),
                // For the scooter survey (`survey.device`): which head unit
                // and which stock software this is. No serial, no identifier.
                "manufacturer" to Build.MANUFACTURER,
                "board" to Build.BOARD,
                "hardware" to Build.HARDWARE,
                "sdk" to Build.VERSION.SDK_INT.toString(),
                "security_patch" to Build.VERSION.SECURITY_PATCH,
                "build_id" to Build.DISPLAY,
                "stock_packages" to stockPackages(),
                "system_props" to systemProps(),
                "sensors" to sensors(),
                "ram_mb" to ramMb(),
                "build_time_ms" to Build.TIME.toString(),
                "elapsed_realtime_ms" to android.os.SystemClock.elapsedRealtime().toString(),
                // Our own installed build number, for About and the log.
                "version_code" to (try {
                    packageFacts(activity.packageManager.getPackageInfo(activity.packageName, 0))?.get("versionCode")?.toString()
                } catch (_: PackageManager.NameNotFoundException) {
                    null
                }).orEmpty(),
            )

    // Per-app external storage needs no permission on API 29 and is what
    // `adb pull` can reach without root. Internal storage is the fallback
    // when the external volume is missing; the log then says so.
    // getExternalFilesDir creates the directory through the storage
    // service and can wait on it (265 ms after a boot; a Gen 3 that had
    // just installed an update never reached its first frame, 2026-12-01),
    // so it runs on its own thread and this read waits only briefly: null
    // means not yet, and the logger asks again later.
    private val externalDir = java.util.concurrent.FutureTask {
        val external = try {
            activity.getExternalFilesDir(null)
        } catch (_: Exception) {
            null
        }
        (external ?: activity.filesDir)?.absolutePath
    }.also { Thread(it, "opendash-external-dir").apply { isDaemon = true }.start() }

    // Already made by Android when the process starts: no wait, unlike the
    // external folder above.
    override fun internalFilesDir(): String? = try {
        activity.filesDir?.absolutePath
    } catch (_: Exception) {
        null
    }

    override fun externalFilesDir(): String? = try {
        externalDir.get(400, java.util.concurrent.TimeUnit.MILLISECONDS)
    } catch (_: Exception) {
        null
    }

    // The reads Dart also calls directly (pigeons/platform_reads.dart). They
    // run on the thread that builds frames: nothing here may block.
    override fun isInstalled(packageName: String): Boolean = try {
        activity.packageManager.getPackageInfo(packageName, 0)
        true
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    override fun canInstallApks(): Boolean = activity.packageManager.canRequestPackageInstalls()

    override fun canDrawOverlays(): Boolean = ReturnOverlay.allowed(activity)

    override fun hasNotificationAccess(): Boolean =
        Settings.Secure.getString(activity.contentResolver, "enabled_notification_listeners")
            .orEmpty().split(":").any { it.startsWith(activity.packageName + "/") }

    override fun hasIslandBack(): Boolean = IslandBackService.connected || HelperBridge.canBack

    override fun canWriteSettings(): Boolean = Hotspot.canWriteSettings(activity)

    override fun downloadProgress(filename: String): Long = progress[filename]?.get() ?: 0L

    /// Whether [packageName] can be opened: "ok", "uninstalled" (gone, or
    /// removed for this user with `pm uninstall --user 0`), "disabled"
    /// (`pm disable-user`, Android Settings) or "no_launcher". A disabled
    /// package still has a PackageInfo, so isInstalled says yes to it.
    private fun appState(packageName: String): String {
        val pm = activity.packageManager
        val info = try {
            pm.getApplicationInfo(packageName, 0)
        } catch (_: PackageManager.NameNotFoundException) {
            return "uninstalled"
        }
        val setting = try {
            pm.getApplicationEnabledSetting(packageName)
        } catch (_: IllegalArgumentException) {
            return "uninstalled"
        }
        if (!info.enabled || setting == PackageManager.COMPONENT_ENABLED_STATE_DISABLED ||
            setting == PackageManager.COMPONENT_ENABLED_STATE_DISABLED_USER ||
            setting == PackageManager.COMPONENT_ENABLED_STATE_DISABLED_UNTIL_USED
        ) return "disabled"
        return if (launchIntent(packageName) != null) "ok" else "no_launcher"
    }

    private fun launchApp(packageName: String, result: MethodChannel.Result) {
        val intent = launchIntent(packageName)
        if (intent != null) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            FrontApp.opened(System.currentTimeMillis())
            activity.startActivity(intent)
            result.success(true)
        } else {
            result.success(false)
        }
    }

    private fun launchIntent(packageName: String): Intent? {
        val pm = activity.packageManager
        var intent = pm.getLaunchIntentForPackage(packageName)
        if (intent == null) {
            // Some HOME launchers (Launcher3 among them) register only
            // CATEGORY_HOME, not CATEGORY_LAUNCHER, so the launch intent
            // lookup misses them. Resolve by HOME intent and match the package.
            val home = Intent(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_HOME) }
            val match = pm.queryIntentActivities(home, 0)
                .firstOrNull { it.activityInfo.packageName == packageName }
            if (match != null) {
                intent = Intent(Intent.ACTION_MAIN).apply {
                    addCategory(Intent.CATEGORY_HOME)
                    setClassName(packageName, match.activityInfo.name)
                }
            }
        }
        return intent
    }

    // The system "default home" chooser: an explicit, reversible choice in
    // Android's own UI rather than a silent launcher switch.
    /// Android's per-source "Install unknown apps" switch for OpenDash. The
    /// installer otherwise stops at "For your security, your phone is not
    /// allowed to install unknown apps from this source".
    private fun openInstallPermissionSettings(result: MethodChannel.Result) =
        openSettingsFor(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, result)

    /// A per-app system permission screen for OpenDash, started from our own
    /// activity with no NEW_TASK so it lands on top of the dashboard and Back
    /// returns here. With NEW_TASK it joined the Settings task a rider had
    /// left open from Apps, and Back went to that Settings page instead.
    private fun openSettingsFor(action: String, result: MethodChannel.Result) {
        try {
            val intent = Intent(action, Uri.parse("package:${activity.packageName}"))
            activity.startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            result.success(false)
        }
    }

    /// Without NEW_TASK, like the permission screens: the page sits on top of
    /// the dashboard in our own task, so its own back arrow comes back here
    /// even where Android hides the island and the pill (the hotspot page).
    /// The first intent that resolves is used.
    private fun openInOurTask(result: MethodChannel.Result, vararg intents: Intent) {
        for (intent in intents) {
            try {
                activity.startActivity(intent)
                result.success(true)
                return
            } catch (_: Exception) {
            }
        }
        result.success(false)
    }

    private fun openHomeSettings(result: MethodChannel.Result) {
        try {
            val intent = Intent(Settings.ACTION_HOME_SETTINGS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(intent)
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun installApk(filePath: String, result: MethodChannel.Result) {
        try {
            val file = File(filePath)
            if (!file.exists()) {
                result.success(false)
                return
            }
            val uri = FileProvider.getUriForFile(
                activity,
                "${activity.packageName}.fileprovider",
                file
            )
            // In our task, like the permission screens, so finishing or
            // cancelling the installer lands back on the dashboard. Asked
            // for from the Apps sheet over another app (the dashboard not in
            // front), in a task of its own: our task would bring the
            // dashboard up under it, and the rider is back in their app after.
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                if ((activity as? MainActivity)?.let { it.covered || it.stopped } == true) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            result.success(false)
        }
    }

    /// The catalog points at GitHub release pages; once the page's
    /// HTML was saved as the .apk and the installer said "problem parsing the
    /// package". Resolve a release page to the APK asset of the catalog's
    /// tested version, require HTTP 200, and only hand over a file that
    /// starts like a zip (an APK is one). Dart then checks its SHA-256.

    /// The package whose screen is in front, as Android's usage log has it:
    /// null without "Usage access" for OpenDash, "" when it has not said
    /// yet. Only the events since the last call are read ([FrontApp]).
    private fun readForegroundPackage(): String? {
        val ops = activity.getSystemService(android.app.AppOpsManager::class.java)
        @Suppress("DEPRECATION")
        val mode = ops.checkOpNoThrow(android.app.AppOpsManager.OPSTR_GET_USAGE_STATS, android.os.Process.myUid(), activity.packageName)
        if (mode != android.app.AppOpsManager.MODE_ALLOWED) return null
        // The last resumed package can outlive the lit screen. It must
        // not trigger a return from projection while the display is off.
        if (activity.getSystemService(android.os.PowerManager::class.java)?.isInteractive == false) return ""
        val usage = activity.getSystemService(android.app.usage.UsageStatsManager::class.java) ?: return null
        val now = System.currentTimeMillis()
        val (from, gap) = FrontApp.from(now)
        val events = usage.queryEvents(from, now)
        val event = android.app.usage.UsageEvents.Event()
        val resumed = mutableListOf<String>()
        var at = 0L
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            @Suppress("DEPRECATION")
            if (event.eventType == android.app.usage.UsageEvents.Event.MOVE_TO_FOREGROUND) {
                resumed += event.packageName
                at = event.timeStamp
            }
        }
        // How old the event behind each answer is: a stale answer and an app
        // that really came forward again read the same without it.
        if (FrontApp.take(now, gap, resumed)) {
            Analytics.log(
                "apps",
                "front_read",
                mapOf("package" to FrontApp.front, "age_ms" to if (resumed.isEmpty()) null else now - at, "gap" to gap, "events" to resumed.size),
            )
        }
        return FrontApp.front
    }

    /// The download in flight for each file name, for "cancelDownload".
    private val downloads = java.util.concurrent.ConcurrentHashMap<String, okhttp3.Call>()

    /// Bytes written so far for each download (an app's or OpenDash's own),
    /// for "downloadProgress".
    private val progress = java.util.concurrent.ConcurrentHashMap<String, java.util.concurrent.atomic.AtomicLong>()

    /// [url] as it is, to the downloads folder: OpenDash's own update,
    /// whose address came from the release it was found in, through the
    /// pinned client when its source is pinned ([cert]). No resume.
    private fun downloadDirect(url: String, filename: String, result: MethodChannel.Result, cert: String? = null) {
        Thread {
            val written = java.util.concurrent.atomic.AtomicLong(0)
            progress[filename] = written
            val path = try {
                val dir = File(activity.cacheDir, "apks")
                dir.mkdirs()
                val outFile = File(dir, filename)
                outFile.delete()
                val client = if (cert.isNullOrEmpty()) Net.download else PinnedSource.client(Net.download, cert)
                val download = client.newCall(request(url).build())
                downloads[filename] = download
                try {
                    download.execute().use { response ->
                        if (response.code != HttpURLConnection.HTTP_OK) throw IllegalStateException("HTTP ${response.code}")
                        response.body!!.byteStream().use { input ->
                            outFile.outputStream().use { out ->
                                val buffer = ByteArray(1 shl 16)
                                while (true) {
                                    val n = input.read(buffer)
                                    if (n < 0) break
                                    out.write(buffer, 0, n)
                                    written.addAndGet(n.toLong())
                                }
                            }
                        }
                    }
                } catch (e: Exception) {
                    outFile.delete()
                    throw e
                } finally {
                    downloads.remove(filename)
                }
                if (!looksLikeApk(outFile)) {
                    outFile.delete()
                    throw IllegalStateException("not an APK")
                }
                outFile.absolutePath
            } catch (e: Exception) {
                Analytics.log("platform", "direct_download", mapOf("ok" to false, "error" to e.javaClass.simpleName))
                null
            }
            activity.runOnUiThread { result.success(path) }
        }.start()
    }

    private fun downloadFile(url: String, filename: String, version: String, asset: String, via: Via?, result: MethodChannel.Result) {
        Thread {
            var failure: String? = null
            val written = java.util.concurrent.atomic.AtomicLong(0)
            progress[filename] = written
            val path = try {
                val (apkUrl, cert) = resolveApkUrl(url, version, asset, via)
                val dir = File(activity.cacheDir, "apks")
                dir.mkdirs()
                val outFile = File(dir, filename)
                outFile.delete()
                val client = if (cert.isNullOrEmpty()) Net.download else PinnedSource.client(Net.download, cert)
                val download = client.newCall(request(apkUrl).build())
                downloads[filename] = download
                try {
                    download.execute().use { response ->
                        if (response.code != HttpURLConnection.HTTP_OK) throw HttpStatusException(response.code, api = false, response.request.url.host)
                        response.body!!.byteStream().use { input ->
                            outFile.outputStream().use { out ->
                                val buffer = ByteArray(1 shl 16)
                                while (true) {
                                    val n = input.read(buffer)
                                    if (n < 0) break
                                    out.write(buffer, 0, n)
                                    written.addAndGet(n.toLong())
                                }
                            }
                        }
                    }
                } catch (e: Exception) {
                    // Cancelled or cut off: what was written is no use.
                    outFile.delete()
                    throw e
                } finally {
                    downloads.remove(filename)
                }
                if (!looksLikeApk(outFile)) {
                    outFile.delete()
                    throw IllegalStateException("not an APK")
                }
                Analytics.log("platform", "apk_download", mapOf("ok" to true, "bytes" to outFile.length()))
                outFile.absolutePath
            } catch (e: Exception) {
                failure = FetchFailure.reason(e, online())
                Analytics.log("platform", "apk_download", mapOf("ok" to false, "reason" to failure, "error" to LogText.error(e)))
                null
            }
            activity.runOnUiThread { if (path == null) result.error(failure ?: "other", null, null) else result.success(path) }
        }.start()
    }

    /// [quick] is for the small questions asked of GitHub's API: they answer
    /// in well under a second or not at all, and the rider is looking at a
    /// spinner. A download keeps the long limits; its read timeout is per
    /// read, so only a stalled transfer runs into it.
    private fun request(url: String) = okhttp3.Request.Builder().url(url).header("User-Agent", "OpenDash")

    /// A small text file (the app catalogue and its signature): `status`,
    /// `etag`, and `body` on a 200. Status 0 for no answer, or for a body
    /// over [FETCH_TEXT_CAP], which no catalogue comes near. [cert]: the
    /// host is an update source pinned to that certificate ([PinnedSource.client]).
    private fun fetchText(url: String, etag: String?, cert: String? = null, headers: Map<String, String> = emptyMap()): Map<String, Any?> = try {
        val builder = request(url)
        if (etag != null) builder.header("If-None-Match", etag)
        headers.forEach { (name, value) -> builder.header(name, value) }
        (if (cert.isNullOrEmpty()) Net.quick else PinnedSource.client(Net.quick, cert)).newCall(builder.build()).execute().use { response ->
            val tag = response.header("ETag")
            if (response.code != 200) return@use mapOf<String, Any?>("status" to response.code, "etag" to tag)
            val body = response.body!!
            if (body.source().request(FETCH_TEXT_CAP + 1)) return@use mapOf<String, Any?>("status" to 0, "error" to "too-large")
            mapOf<String, Any?>("status" to 200, "etag" to tag, "body" to body.string())
        }
    } catch (e: Exception) {
        mapOf<String, Any?>("status" to 0, "error" to e.javaClass.simpleName)
    }

    /// A small binary file (a theme pack or its preview from the gallery):
    /// `status` and `body` on a 200. Status 0 for no answer, or for a body
    /// over [max] bytes. Through [Net.download]: a pack is a few MB on a
    /// slow link, and its read timeout is per read.
    private fun fetchBytes(url: String, max: Long, cert: String?): Map<String, Any?> = try {
        if (!url.startsWith("https://")) throw IllegalArgumentException("https only")
        (if (cert.isNullOrEmpty()) Net.download else PinnedSource.client(Net.download, cert)).newCall(request(url).build()).execute().use { response ->
            if (response.code != 200) return@use mapOf<String, Any?>("status" to response.code)
            val source = response.body!!.source()
            // Counted as it arrives, under the address ("downloadProgress"):
            // a theme of a few megabytes took minutes on mobile data with
            // nothing to show for it but "Getting…" (the owner, 2026-12-22).
            val read = java.util.concurrent.atomic.AtomicLong(0)
            progress[url] = read
            val body = okio.Buffer()
            while (true) {
                val n = source.read(body, 64 * 1024)
                if (n == -1L) break
                read.addAndGet(n)
                if (body.size > max) return@use mapOf<String, Any?>("status" to 0, "error" to "too-large")
            }
            mapOf<String, Any?>("status" to 200, "body" to body.readByteArray())
        }
    } catch (e: Exception) {
        mapOf<String, Any?>("status" to 0, "error" to e.javaClass.simpleName)
    } finally {
        progress.remove(url)
    }

    /// `https://github.com/<owner>/<repo>/releases` → the first non-debug
    /// `.apk` asset of the release tagged for [version], never a newer one
    /// ("latest" has been seen to move from 4.0.0-beta2 to 4.0.0 within a
    /// day). With no version: the latest release, or, for projects that only
    /// publish pre-releases (DiPlay; `/releases/latest` is a 404 for them),
    /// the newest non-draft release. Anything else is used as given.
    /// Where the APK of a release is, as the release lookup found it: the
    /// download that follows asks GitHub's API nothing more. Unauthenticated
    /// requests are limited to 60 an hour, and a round of
    /// installs spent them (HTTP 403 on the next download).
    /// With the certificate its host is pinned to, when it came from a
    /// pinned mirror ([Via]).
    /// Kept per source ([Found.via]): a download Dart sends to a mirror after
    /// GitHub's file failed must not be handed GitHub's address again.
    private val found = java.util.concurrent.ConcurrentHashMap<Found, Pair<String, String?>>()

    private data class Found(val url: String, val version: String, val asset: String, val via: String?)

    /// The address of the APK to download and the certificate to trust its
    /// host by (null: the usual CAs). [via]: the mirror Dart chose, for a
    /// GitHub project whose API refused; the mirror's release answer points
    /// its files at itself.
    private fun resolveApkUrl(url: String, version: String, asset: String, via: Via?): Pair<String, String?> {
        MozillaArchive.product(url)?.let { product ->
            found[Found(url, version, asset, null)]?.let { return it }
            val v = version.ifEmpty {
                MozillaArchive.versions(githubJson(MozillaArchive.listingUrl(product)) ?: "", product).firstOrNull()
                    ?: throw NoDownloadException("no releases")
            }
            val name = MozillaArchive.asset(product, v, asset) ?: throw NoDownloadException("no APK in release $v")
            return MozillaArchive.url(product, v, name) to null
        }
        if (version.isNotEmpty()) found[Found(url, version, asset, via?.base)]?.let { return it }
        val api = releasesApi(url, via) ?: return url to null
        val cert = via?.cert
        if (version.isNotEmpty()) {
            val release = taggedRelease(api, version, cert) ?: throw NoDownloadException("no release $version")
            return (apkAsset(release, asset) ?: throw NoDownloadException("no APK in release $version")) to cert
        }
        githubJson("$api/latest", cert)?.let { latest -> apkAsset(JSONObject(latest), asset)?.let { return it to cert } }
        val all = JSONArray(githubJson(page(api, 10), cert) ?: throw NoDownloadException("no releases"))
        for (i in 0 until all.length()) {
            val r = all.getJSONObject(i)
            if (r.optBoolean("draft")) continue
            apkAsset(r, asset)?.let { return it to cert }
        }
        throw NoDownloadException("no APK in any recent release")
    }

    /// Upstream tag styles differ: `v0.2.22` (DiPlay), `v.4.0.0-beta2`
    /// (Headunit Revived). Try the usual spellings, then look through the
    /// release list for a tag that is the version behind a `v` / `v.` prefix.
    private fun taggedRelease(api: String, version: String, cert: String?): JSONObject? {
        for (tag in listOf("v$version", "v.$version", version)) {
            githubJson("$api/tags/$tag", cert)?.let { return JSONObject(it) }
        }
        val all = JSONArray(githubJson(page(api, 100), cert) ?: return null)
        for (i in 0 until all.length()) {
            val r = all.getJSONObject(i)
            if (!r.optBoolean("draft") && r.optString("tag_name").trimStart('v', 'V', '.') == version) return r
        }
        return null
    }

    /// The releases API of a project's releases page: GitHub's, or that of
    /// Codeberg (Forgejo), whose release JSON has the same fields
    /// (`tag_name`, `draft`, `prerelease`, `assets[].name`,
    /// `assets[].browser_download_url`) and the same `/latest` and
    /// `/tags/<tag>`. Null for anything else. With [via], a GitHub project's
    /// releases at that mirror (which speaks GitHub's API), and null for
    /// anything that is not on GitHub.
    private fun releasesApi(url: String, via: Via? = null): String? {
        Regex("^https://github\\.com/([^/]+)/([^/]+)/releases/?$").find(url)?.let { m ->
            return "${via?.base ?: "https://api.github.com"}/repos/${m.groupValues[1]}/${m.groupValues[2]}/releases"
        }
        if (via != null) return null
        Regex("^https://codeberg\\.org/([^/]+)/([^/]+)/releases/?$").find(url)?.let { m ->
            return "https://codeberg.org/api/v1/repos/${m.groupValues[1]}/${m.groupValues[2]}/releases"
        }
        return null
    }

    /// GitHub pages with `per_page`, Forgejo with `limit`; each ignores the other's.
    private fun page(api: String, n: Int) = "$api?per_page=$n&limit=$n"

    /// Whether Android's network in use has been validated as reaching the
    /// internet, for [FetchFailure]. With no ConnectivityManager it is not
    /// said to be offline.
    private fun online(): Boolean {
        val cm = activity.getSystemService(android.net.ConnectivityManager::class.java) ?: return true
        val caps = cm.getNetworkCapabilities(cm.activeNetwork ?: return false) ?: return false
        return caps.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED)
    }

    /// The body for HTTP 200, null for 404, an error otherwise. [cert]: the
    /// host is a mirror pinned to that certificate.
    private fun githubJson(url: String, cert: String? = null): String? {
        val client = if (cert.isNullOrEmpty()) Net.quick else PinnedSource.client(Net.quick, cert)
        val call = client.newCall(request(url).header("Accept", "application/vnd.github+json").build())
        call.execute().use { response ->
            return when (response.code) {
                HttpURLConnection.HTTP_OK -> response.body!!.string()
                HttpURLConnection.HTTP_NOT_FOUND -> null
                else -> throw HttpStatusException(response.code, api = true, response.request.url.host)
            }
        }
    }

    /// The asset whose whole name matches [wanted], a regular expression,
    /// when the catalog gives one (a release with several APKs; a pattern
    /// because the name changes with the version); otherwise the first APK
    /// that is not a debug build.
    private fun apkAsset(release: JSONObject, wanted: String): String? = pickAsset(release, wanted)?.getString("browser_download_url")

    private fun assetName(release: JSONObject, wanted: String): String? = pickAsset(release, wanted)?.getString("name")

    private fun pickAsset(release: JSONObject, wanted: String): JSONObject? {
        val assets = release.optJSONArray("assets") ?: return null
        val pattern = if (wanted.isNotEmpty()) Regex(wanted) else null
        for (i in 0 until assets.length()) {
            val a = assets.getJSONObject(i)
            val name = a.getString("name")
            val match = pattern?.matches(name) ?: (name.endsWith(".apk") && !name.contains("debug", ignoreCase = true))
            if (match) return a
        }
        return null
    }

    private fun looksLikeApk(file: File): Boolean {
        if (file.length() < 4) return false
        val head = ByteArray(4)
        FileInputStream(file).use { it.read(head) }
        return head[0] == 'P'.code.toByte() && head[1] == 'K'.code.toByte() && head[2] == 3.toByte() && head[3] == 4.toByte()
    }

    // ~20 MB to read and hash: off the platform main thread, which also
    // carries the HHMIS callbacks.
    /// What an update is checked against: the package, its version and the
    /// SHA-256 of the certificate it is signed with. Android refuses an
    /// update signed by anyone but the installed app's signer; reading it
    /// here lets the Apps screen say so before the installer does.
    /// `package=versionName(versionCode)` for every installed package of
    /// the scooter's maker, `;`-joined: the versions a pulled log has to be
    /// read against.
    private fun stockPackages(): String = try {
        @Suppress("DEPRECATION")
        activity.packageManager.getInstalledPackages(0)
            .filter { p -> STOCK_PREFIXES.any { p.packageName.startsWith(it) } }
            .sortedBy { it.packageName }
            .joinToString(";") { p ->
                @Suppress("DEPRECATION")
                val code = if (Build.VERSION.SDK_INT >= 28) p.longVersionCode else p.versionCode.toLong()
                "${p.packageName}=${p.versionName.orEmpty()}($code)"
            }
    } catch (_: Exception) {
        ""
    }

    /// `name=value` lines for [SURVEY_PROPS] that are set. `SystemProperties`
    /// is not public API, so a head unit that refuses it gives nothing.
    private fun systemProps(): String = try {
        val get = Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
        SURVEY_PROPS.mapNotNull { name ->
            val value = (get.invoke(null, name) as? String).orEmpty().replace("\n", " ")
            if (value.isEmpty()) null else "$name=$value"
        }.joinToString("\n")
    } catch (_: Exception) {
        ""
    }

    private fun systemProp(name: String): String = try {
        val get = Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
        (get.invoke(null, name) as? String).orEmpty().trim()
    } catch (_: Exception) {
        ""
    }

    private fun launchableApps(): List<Map<String, Any?>>? = try {
        val pm = activity.packageManager
        // OpenDash's own parts are not apps to list: the helper, the link
        // engine, and any other app under OpenDash's package signed like it.
        val own = setOf(activity.packageName, HelperContract.HELPER, LinkContract.ENGINE)
        // OpenAuto and OpenPlay carry OpenDash's name and key but are apps
        // the rider opens: listed, so their tiles show their own icons.
        val riderApps = setOf("${activity.packageName}.auto", "${activity.packageName}.play")
        val isOwnPart = { pkg: String -> pkg !in riderApps && PartInstall.isPart(activity, pkg) && PartInstall.signedLikeUs(activity, pkg) }
        val packages = linkedSetOf<String>()
        for (category in listOf(Intent.CATEGORY_LAUNCHER, Intent.CATEGORY_HOME)) {
            pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(category), 0)
                .mapTo(packages) { it.activityInfo.packageName }
        }
        packages.filter { it !in own && !isOwnPart(it) }.mapNotNull { name ->
            try {
                val info = pm.getPackageInfo(name, SIGNER_FLAGS)
                val app = info.applicationInfo ?: return@mapNotNull null
                mapOf(
                    "package" to name,
                    "label" to app.loadLabel(pm).toString(),
                    "system" to (app.flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0),
                    "audio" to (app.category == ApplicationInfo.CATEGORY_AUDIO),
                    "signers" to signersOf(info),
                )
            } catch (_: PackageManager.NameNotFoundException) {
                null
            }
        }
    } catch (_: Exception) {
        null
    }

    /// Every certificate the package is signed with, and those it rotated
    /// from: a mod is matched by any of them.
    private fun signersOf(info: android.content.pm.PackageInfo): List<String> {
        val s = if (Build.VERSION.SDK_INT >= 28) info.signingInfo else null
        @Suppress("DEPRECATION")
        val certs = (s?.apkContentsSigners.orEmpty().toList() + s?.signingCertificateHistory.orEmpty().toList())
            .ifEmpty { info.signatures.orEmpty().toList() }
        return certs.map { c -> MessageDigest.getInstance("SHA-256").digest(c.toByteArray()).joinToString("") { "%02x".format(it) } }.distinct()
    }

    /// The panel's long side: the icons are drawn for it.
    private fun panelWidth(): Int {
        val size = android.graphics.Point()
        @Suppress("DEPRECATION") activity.windowManager.defaultDisplay.getRealSize(size)
        return maxOf(size.x, size.y, 1)
    }

    /// `type name (vendor)` for each sensor the head unit has: the ambient
    /// light value is not a light sensor on every scooter.
    private fun sensors(): String = try {
        val manager = activity.getSystemService(android.content.Context.SENSOR_SERVICE) as android.hardware.SensorManager
        manager.getSensorList(android.hardware.Sensor.TYPE_ALL)
            .joinToString("\n") { "${it.stringType} ${it.name} (${it.vendor})" }
    } catch (_: Exception) {
        ""
    }

    private fun ramMb(): String = try {
        val info = android.app.ActivityManager.MemoryInfo()
        (activity.getSystemService(android.content.Context.ACTIVITY_SERVICE) as android.app.ActivityManager).getMemoryInfo(info)
        (info.totalMem / (1024 * 1024)).toString()
    } catch (_: Exception) {
        ""
    }

    private fun packageFacts(info: android.content.pm.PackageInfo?): Map<String, Any?>? {
        if (info == null) return null
        @Suppress("DEPRECATION")
        val cert = (if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners?.firstOrNull() else null)
            ?: info.signatures?.firstOrNull()
        @Suppress("DEPRECATION")
        return mapOf(
            "package" to info.packageName,
            "versionCode" to (if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()),
            "versionName" to info.versionName.orEmpty(),
            "signer" to cert?.let { c ->
                MessageDigest.getInstance("SHA-256").digest(c.toByteArray()).joinToString("") { "%02x".format(it) }
            },
            "signers" to signersOf(info),
        )
    }

    /// The newest [count] releases of a project, newest first, drafts left
    /// out: `{version, title, prerelease, asset, size}`, where `asset` is the APK
    /// [downloadFile] would fetch from it (null when it has none). Which of
    /// them is offered (the stable channel, a title, an APK) is decided in
    /// Dart (`CatalogApp.offered`). Null when GitHub cannot be reached. Never
    /// downloads anything.
    /// [via]: ask that mirror instead of the project's own host, which Dart
    /// does when GitHub's API refused; only a GitHub project goes there.
    private fun appReleases(url: String, asset: String, count: Int, via: Via?, result: MethodChannel.Result) {
        Thread {
            var failure: String? = null
            val listed: List<Map<String, Any?>>? = try {
                val api = releasesApi(url, via)
                val product = if (via == null) MozillaArchive.product(url) else null
                if (product != null) {
                    archiveReleases(url, product, asset, count)
                } else if (api == null) {
                    emptyList()
                } else {
                    val all = JSONArray(githubJson(page(api, count), via?.cert) ?: "[]")
                    (0 until all.length()).map { all.getJSONObject(it) }.filter { !it.optBoolean("draft") }.map { r ->
                        val version = r.optString("tag_name").trimStart('v', 'V', '.')
                        apkAsset(r, asset)?.let { found[Found(url, version, asset, via?.base)] = it to via?.cert }
                        mapOf(
                            "version" to version,
                            "title" to r.optString("name"),
                            "prerelease" to r.optBoolean("prerelease"),
                            "asset" to assetName(r, asset),
                            "size" to pickAsset(r, asset)?.optLong("size")?.takeIf { it > 0 },
                        )
                    }
                }
            } catch (e: Exception) {
                failure = FetchFailure.reason(e, online())
                Analytics.log("platform", "latest_release", mapOf("ok" to false, "reason" to failure, "mirror" to (via != null), "error" to LogText.error(e)))
                null
            }
            activity.runOnUiThread { if (listed == null) result.error(failure ?: "other", null, null) else result.success(listed) }
        }.start()
    }

    /// [appReleases] for Mozilla's archive: the newest [count] versions in
    /// its listing, each with the APK [asset] names. Its size is asked of the
    /// newest alone (one HEAD), for the install dialog.
    private fun archiveReleases(url: String, product: String, asset: String, count: Int): List<Map<String, Any?>> {
        val versions = MozillaArchive.versions(githubJson(MozillaArchive.listingUrl(product)) ?: "", product).take(count)
        return versions.mapIndexed { i, version ->
            val name = MozillaArchive.asset(product, version, asset)
            name?.let { found[Found(url, version, asset, null)] = MozillaArchive.url(product, version, it) to null }
            mapOf(
                "version" to version,
                "title" to version,
                "prerelease" to false,
                "asset" to name,
                "size" to if (i == 0 && name != null) contentLength(MozillaArchive.url(product, version, name)) else null,
            )
        }
    }

    /// The size a HEAD says, or null.
    private fun contentLength(url: String): Long? = try {
        Net.quick.newCall(request(url).head().build()).execute().use { r ->
            if (r.code == HttpURLConnection.HTTP_OK) r.header("Content-Length")?.toLongOrNull()?.takeIf { it > 0 } else null
        }
    } catch (_: Exception) {
        null
    }

    /// What each network the head unit is on can reach of GitHub, a stage at
    /// a time: the name looked up, a connection opened, an answer over
    /// HTTPS. On a scooter every release lookup away from Wi-Fi
    /// timed out and nothing said which of the three it was. Reads only;
    /// the head unit's own address is left out.
    private fun networkCheck(result: MethodChannel.Result) {
        // An exception that leaves a bare thread ends the whole app, not
        // just the check.
        Thread {
            val found = try {
                checkNetworks()
            } catch (e: Exception) {
                Analytics.log("net", "check_error", mapOf("error" to LogText.error(e)))
                emptyList()
            }
            activity.runOnUiThread { result.success(found) }
        }.start()
    }

    private fun checkNetworks(): List<Map<String, Any?>> {
        run {
            val cm = activity.getSystemService(android.net.ConnectivityManager::class.java)
            // GitHub's three, the update mirror (`server/mirror`, where
            // updates are asked when GitHub does not answer), then four that
            // are not GitHub, to tell "GitHub is not let through" from
            // "nothing is": two ordinary sites, and Cloudflare by address
            // over IPv4 and over IPv6 (GitHub has IPv4 only). On mobile
            // data, GitHub's names have resolved and connected, and then
            // nothing came back.
            val hosts = listOf(
                "api.github.com", "github.com", "release-assets.githubusercontent.com",
                "opendash-releases.abhijithvijayan.workers.dev",
                "www.google.com", "example.com", "1.1.1.1", "2606:4700:4700::1111",
            )
            val rows = mutableListOf<Pair<Map<String, Any?>, List<java.util.concurrent.ConcurrentHashMap<String, Any>>>>()
            val threads = mutableListOf<Thread>()
            for (network in cm?.allNetworks.orEmpty()) {
                val facts = Net.facts(cm, network) ?: continue
                // Whether 1.1.1.1 can be reached over this network and
                // resolves the name; OpenDash's own requests rely on it.
                val fallback = java.util.concurrent.ConcurrentHashMap<String, Any>()
                threads += Thread {
                    val t = android.os.SystemClock.elapsedRealtime()
                    try {
                        fallback["addresses"] = Net.cloudflare(network.socketFactory).lookup(hosts.first()).size
                        fallback["ok"] = true
                    } catch (e: Exception) {
                        fallback["ok"] = false
                        fallback["error"] = LogText.error(e.cause ?: e, 80)
                    }
                    fallback["took_ms"] = android.os.SystemClock.elapsedRealtime() - t
                    // Port 853 is what Android's own Private DNS setting would
                    // use: whether a system-wide switch could work here.
                    try {
                        network.socketFactory.createSocket().use { it.connect(java.net.InetSocketAddress(Net.CLOUDFLARE_DNS.first(), 853), 5_000) }
                        fallback["dot"] = true
                    } catch (e: Exception) {
                        fallback["dot"] = false
                    }
                }.also { it.isDaemon = true; it.start() }
                val checks = hosts.map { host ->
                    val row = java.util.concurrent.ConcurrentHashMap<String, Any>(mapOf("host" to host, "stage" to "dns"))
                    threads += Thread { reach(network, host, row) }.also { it.isDaemon = true; it.start() }
                    row
                }
                // GitHub asked at its address with no SNI, as OpenDash's own
                // requests are when GitHub by name stalls (DirectTls).
                val direct = java.util.concurrent.ConcurrentHashMap<String, Any>(mapOf("host" to DIRECT_HOST, "stage" to "dns"))
                threads += Thread { reachByAddress(network, direct) }.also { it.isDaemon = true; it.start() }
                // Each resolver OpenDash asks names of, at its own address.
                val resolvers = Net.RESOLVERS.map { (name, address) ->
                    val row = java.util.concurrent.ConcurrentHashMap<String, Any>(mapOf("name" to name))
                    threads += Thread {
                        val t = android.os.SystemClock.elapsedRealtime()
                        try {
                            row["addresses"] = Net.resolverAt(address, network.socketFactory).lookup(DIRECT_HOST).size
                            row["ok"] = true
                        } catch (e: Exception) {
                            row["ok"] = false
                            row["error"] = LogText.error(e.cause ?: e, 80)
                        }
                        row["took_ms"] = android.os.SystemClock.elapsedRealtime() - t
                    }.also { it.isDaemon = true; it.start() }
                    row
                }
                // The release list asked whole, each way OpenDash asks for
                // it: how much of a large answer this network lets through.
                val volume = listOf("github_by_address", "mirror").map { what ->
                    val row = java.util.concurrent.ConcurrentHashMap<String, Any>(mapOf("what" to what))
                    threads += Thread { largeAnswer(network, what == "github_by_address", row) }.also { it.isDaemon = true; it.start() }
                    row
                }
                rows += (facts + ("cloudflare" to fallback) + ("direct" to direct) + ("resolvers" to resolvers) + ("volume" to volume)) to checks
            }
            // A name lookup has no timeout of its own: what has not answered
            // by now is reported as stuck at the stage it reached.
            val until = android.os.SystemClock.elapsedRealtime() + 20_000
            for (t in threads) t.join(maxOf(1, until - android.os.SystemClock.elapsedRealtime()))
            val found = rows.map { (facts, checks) ->
                facts + ("cloudflare" to HashMap(facts["cloudflare"] as Map<*, *>)) +
                    ("direct" to HashMap(facts["direct"] as Map<*, *>)) +
                    ("resolvers" to (facts["resolvers"] as List<*>).map { HashMap(it as Map<*, *>) }) +
                    ("volume" to (facts["volume"] as List<*>).map { HashMap(it as Map<*, *>) }) +
                    ("hosts" to checks.map { HashMap(it) })
            }
            return found
        }
    }

    /// [DIRECT_HOST] at its address over one network, no SNI, its certificate
    /// checked against the name; stages as [reach]. The address is looked up
    /// as OpenDash's requests look it up (Cloudflare first), never logged.
    private fun reachByAddress(network: android.net.Network, row: MutableMap<String, Any>) {
        fun now() = android.os.SystemClock.elapsedRealtime()
        var t = now()
        try {
            val addresses = try {
                Net.resolverAt(Net.RESOLVERS.first().second, network.socketFactory).lookup(DIRECT_HOST)
            } catch (_: Exception) {
                network.getAllByName(DIRECT_HOST).toList()
            }
            val address = addresses.firstOrNull { it is java.net.Inet4Address } ?: addresses.first()
            row["dns_ms"] = now() - t
            row["stage"] = "https"
            t = now()
            val url = okhttp3.HttpUrl.Builder().scheme("https").host(address.hostAddress!!).build()
            Net.byAddressClient(DIRECT_HOST, network.socketFactory)
                .newCall(okhttp3.Request.Builder().url(url).head().header("Host", DIRECT_HOST).header("User-Agent", "OpenDash").build())
                .execute().use { row["status"] = it.code }
            row["https_ms"] = now() - t
            row["stage"] = "done"
        } catch (e: Exception) {
            row["error"] = LogText.error(e, 80)
            row["failed_ms"] = now() - t
        }
    }

    /// OpenDash's release list read to its end over one network, from GitHub
    /// at its address ([byAddress], as `DirectTls`) or from the update mirror
    /// by name, uncompressed so the count is the size: `bytes` is how much
    /// had arrived when it ended or stopped. On the scooter's mobile data
    /// (2026-12-07) the small requests of this check all answered while the
    /// same list, asked for an update, never arrived whole.
    private fun largeAnswer(network: android.net.Network, byAddress: Boolean, row: MutableMap<String, Any>) {
        fun now() = android.os.SystemClock.elapsedRealtime()
        val t = now()
        row["bytes"] = 0
        row["done"] = false
        try {
            val body: java.io.InputStream
            val closing: java.io.Closeable
            if (byAddress) {
                val addresses = network.getAllByName(DIRECT_HOST)
                val address = addresses.firstOrNull { it is java.net.Inet4Address } ?: addresses.first()
                val url = "https://$DIRECT_HOST$LARGE_PATH".toHttpUrl().newBuilder().host(address.hostAddress!!).build()
                val response = Net.byAddressClient(DIRECT_HOST, network.socketFactory).newCall(
                    okhttp3.Request.Builder().url(url).header("Host", DIRECT_HOST).header("User-Agent", "OpenDash")
                        .header("Accept", "application/vnd.github+json").header("Accept-Encoding", "identity").build(),
                ).execute()
                row["status"] = response.code
                body = response.body!!.byteStream()
                closing = response
            } else {
                val conn = network.openConnection(URL("https://$MIRROR_HOST/gh$LARGE_PATH")) as HttpURLConnection
                conn.connectTimeout = 8_000
                conn.readTimeout = 8_000
                conn.setRequestProperty("User-Agent", "OpenDash")
                conn.setRequestProperty("Accept-Encoding", "identity")
                row["status"] = conn.responseCode
                body = if (conn.responseCode < 400) conn.inputStream else (conn.errorStream ?: java.io.ByteArrayInputStream(ByteArray(0)))
                closing = java.io.Closeable { conn.disconnect() }
            }
            row["headers_ms"] = now() - t
            closing.use {
                val buffer = ByteArray(4096)
                var total = 0
                while (true) {
                    val n = body.read(buffer)
                    if (n < 0) break
                    total += n
                    row["bytes"] = total
                }
            }
            row["done"] = true
        } catch (e: Exception) {
            row["error"] = LogText.error(e, 80)
        }
        row["ms"] = now() - t
    }

    /// One host over one network. `stage` is where it is, or where it
    /// stopped: dns, connect, https, then done.
    private fun reach(network: android.net.Network, host: String, row: MutableMap<String, Any>) {
        fun now() = android.os.SystemClock.elapsedRealtime()
        var t = now()
        try {
            val addresses = network.getAllByName(host)
            row["dns_ms"] = now() - t
            row["addresses"] = addresses.size
            row["v6"] = addresses.count { it is java.net.Inet6Address }
            row["stage"] = "connect"
            t = now()
            network.socketFactory.createSocket().use { it.connect(java.net.InetSocketAddress(addresses.first(), 443), 8_000) }
            row["connect_ms"] = now() - t
            row["stage"] = "https"
            t = now()
            val conn = network.openConnection(URL(if (host.contains(':')) "https://[$host]/" else "https://$host/")) as HttpURLConnection
            try {
                conn.connectTimeout = 8_000
                conn.readTimeout = 8_000
                conn.requestMethod = "HEAD"
                conn.instanceFollowRedirects = false
                conn.setRequestProperty("User-Agent", "OpenDash")
                row["status"] = conn.responseCode
            } finally {
                conn.disconnect()
            }
            row["https_ms"] = now() - t
            row["stage"] = "done"
        } catch (e: Exception) {
            row["error"] = LogText.error(e, 80)
            row["failed_ms"] = now() - t
        }
    }
}
