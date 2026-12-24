package com.sundo.my_routine

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.RemoteViews
import android.widget.RemoteViewsService

/** Android 11 이하에서 오늘의 루틴과 투두 위젯의 ListView 행을 만든다. 어느 위젯의 목록인지는 intent extra로 구분한다. */
class RowWidgetService : RemoteViewsService() {

    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory =
        RowFactory(applicationContext, intent.getStringExtra(EXTRA_KIND) ?: WidgetSnapshot.KIND_ROUTINE)

    companion object {
        private const val EXTRA_KIND = "kind"

        /** 위젯마다 data URI가 달라야 시스템이 Intent를 같은 것으로 보고 Factory를 섞어 쓰지 않는다. */
        fun intent(context: Context, widgetId: Int, kind: String): Intent =
            Intent(context, RowWidgetService::class.java)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
                .putExtra(EXTRA_KIND, kind)
                .setData(Uri.parse("myroutine-widget://list/$kind/$widgetId"))
    }
}

private class RowFactory(
    private val context: Context,
    private val kind: String,
) : RemoteViewsService.RemoteViewsFactory {

    private var rows: List<WidgetRow> = emptyList()

    override fun onCreate() = Unit

    // 바인더 스레드에서 불리므로 동기로 읽어도 된다. 오래된(어제) 스냅샷이면 빈 목록으로 둔다.
    override fun onDataSetChanged() {
        val s = WidgetSnapshot.load(context)
        rows = if (s == null || s.isStale) emptyList() else s.rowsFor(kind)
    }

    override fun onDestroy() {
        rows = emptyList()
    }

    override fun getCount() = rows.size

    override fun getViewAt(position: Int): RemoteViews {
        val r = rows.getOrNull(position) ?: return RemoteViews(context.packageName, R.layout.widget_row_item)
        return WidgetUi.rowView(context, r)
    }

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount() = 1

    override fun getItemId(position: Int) = position.toLong()

    override fun hasStableIds() = false
}
