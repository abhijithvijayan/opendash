package `in`.abhijithvijayan.opendash.helper

import android.app.Service
import android.content.Intent
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger

/// The bound service OpenDash talks to. Only an app signed like the helper
/// can bind (the manifest's signature permission). It decides nothing: what
/// OpenDash says goes into [Hub].
class HelperLink : Service() {
    private val inbox = Messenger(object : Handler(Looper.getMainLooper()) {
        override fun handleMessage(msg: Message) {
            Hub.heard()
            when (msg.what) {
                HelperContract.MSG_HELLO -> msg.replyTo?.let { Hub.hello(it) }
                HelperContract.MSG_STATE -> Hub.state(msg.data)
                HelperContract.MSG_ISLAND -> Hub.island(msg.data.getString(HelperContract.K_MODEL))
                HelperContract.MSG_BACK -> Hub.back()
                HelperContract.MSG_UPDATING -> {
                    Updates.start(msg.data.getLong(HelperContract.K_EXPECT_MS, Updates.DEFAULT_EXPECT_MS))
                    Hub.onChange?.invoke()
                }
            }
        }
    })

    override fun onBind(intent: Intent?): IBinder = inbox.binder

    override fun onUnbind(intent: Intent?): Boolean {
        Hub.gone()
        return false
    }
}
