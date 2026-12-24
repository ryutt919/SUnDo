package com.sundo.my_routine

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.Operation
import androidx.work.OutOfQuotaPolicy
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import es.antonborri.home_widget.HomeWidgetBackgroundWorker
import es.antonborri.home_widget.HomeWidgetPlugin
import io.flutter.FlutterInjector
import java.util.concurrent.TimeUnit

/**
 * Dart 백그라운드 콜백을 실행한다. home_widget의 HomeWidgetBackgroundReceiver는 작업을 APPEND로 이어 붙여,
 * 한 번 실패하면(예: 앱을 열기 전에 자정 갱신이 먼저 돈 경우) 그 뒤의 체크가 모두 실행되지 않는다.
 * 여기서는 같은 이름의 줄에 APPEND_OR_REPLACE로 넣어, 이미 막힌 줄도 새로 시작하게 한다.
 */
object WidgetWork {
    // home_widget 0.10.0의 HomeWidgetBackgroundWorker가 쓰는 이름과 같아야 한다.
    private const val UNIQUE_WORK_NAME = "home_widget_background"
    private const val DATA_KEY = "uri_data"
    private const val KEEP_WORK_NAME = "widget_keep_pending"

    /** 메인 스레드에서 부른다. */
    fun enqueue(context: Context, uri: String): Operation {
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(context.applicationContext)
        loader.ensureInitializationComplete(context.applicationContext, null)

        val request = OneTimeWorkRequestBuilder<HomeWidgetBackgroundWorker>()
            .setInputData(Data.Builder().putString(DATA_KEY, uri).build())
        // 절전 상태에서도 체크가 미뤄지지 않게 한다. Android 11 이하는 포그라운드 알림이 필요해서 쓰지 않는다.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            request.setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
        }
        val manager = WorkManager.getInstance(context)
        keepPending(manager)
        return manager.enqueueUniqueWork(UNIQUE_WORK_NAME, ExistingWorkPolicy.APPEND_OR_REPLACE, request.build())
    }

    /**
     * 남은 작업이 없어지면 WorkManager가 자기 수신기를 끄고, 시스템은 이를 앱이 바뀐 것으로 알려
     * 1초 뒤 위젯을 처음부터 다시 만든다(목록이 깜빡인다). 먼 미래의 빈 작업을 하나 남겨 두어 막는다.
     */
    private fun keepPending(manager: WorkManager) {
        val request = OneTimeWorkRequestBuilder<KeepPendingWorker>().setInitialDelay(3650, TimeUnit.DAYS).build()
        manager.enqueueUniqueWork(KEEP_WORK_NAME, ExistingWorkPolicy.KEEP, request)
    }
}

/** WidgetWork.keepPending이 남겨 두는 빈 작업. */
class KeepPendingWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result = Result.success()
}

/** 체크 버튼을 누르면 위젯을 먼저 바꿔 그리고, 저장은 Dart 백그라운드 콜백에 맡긴다. */
class WidgetCheckReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val uri = intent.data ?: return
        val id = uri.getQueryParameter("id") ?: return
        val snapshot = WidgetSnapshot.load(context)
        val listKind = if (uri.host == "toggletodo") WidgetSnapshot.KIND_TODO else WidgetSnapshot.KIND_ROUTINE
        val row = snapshot?.takeUnless { it.isStale }?.rowsFor(listKind)?.find { it.id == id }
        if (snapshot == null || row == null) {
            RowWidgetProvider.redrawAll(context)
            return
        }

        val done = !row.done
        val at = System.currentTimeMillis()
        HomeWidgetPlugin.getData(context).edit().putString(WidgetSnapshot.pendingKey(row), "$done|$at").apply()
        RowWidgetProvider.redrawAll(context)

        // 뒤집으라는 요청이 아니라 바뀐 뒤의 값을 보내, 같은 요청이 두 번 처리돼도 결과가 같다.
        val request = Uri.Builder().scheme("myroutine").authority(uri.host)
            .appendQueryParameter("id", id)
            .appendQueryParameter("done", done.toString())
            .appendQueryParameter("date", snapshot.date)
            .appendQueryParameter("at", at.toString())
            .build()
        // 작업이 기록되기 전에 프로세스가 꺼져 체크를 잃지 않게 기다린다.
        val result = goAsync()
        WidgetWork.enqueue(context, request.toString()).result.addListener({ result.finish() }, { it.run() })
    }
}
