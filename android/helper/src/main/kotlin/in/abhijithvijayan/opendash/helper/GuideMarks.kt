package `in`.abhijithvijayan.opendash.helper

import android.content.Context
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout

/// One step of the island guide, hung under the island and its row in the
/// island's own window: what to try, how far along, Skip and Next. Every
/// word and the step itself come from OpenDash's model (`guide`); the
/// rider's choice goes back as [HelperContract.EV_GUIDE]. Never shown on
/// the move or locked (`Rules`).
object GuideMarks {
    fun view(context: Context, l: Look, guide: Map<*, *>, choose: (String) -> Unit): View {
        val card = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            background = l.rounded(l.glass, 28f, l.ink)
            elevation = l.pxf(12f)
            setPadding(l.px(24f), l.px(18f), l.px(16f), l.px(8f))
        }
        val index = (guide["index"] as? Number)?.toInt() ?: 1
        val of = (guide["of"] as? Number)?.toInt() ?: 5
        card.addView(l.text(20f, l.ash, weight = 500).apply { text = "$index of $of" })
        card.addView(
            l.text(24f, l.ink).apply {
                text = guide["text"] as? String ?: ""
                maxLines = 2
            },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = l.px(6f) },
        )
        val buttons = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
        buttons.addView(View(context), LinearLayout.LayoutParams(0, 1, 1f))
        buttons.addView(l.button(guide["skip"] as? String ?: "Skip", null, false, 64f, 88f, 22f) { choose("skip") })
        buttons.addView(
            l.button(guide["next"] as? String ?: "Next", null, true, 64f, 88f, 22f) { choose("next") },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = l.px(12f) },
        )
        card.addView(buttons)
        return card
    }
}
