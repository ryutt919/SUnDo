package com.sundo.my_routine

import android.content.Context
import android.util.Log
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONException
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

data class WidgetRow(
    val id: String,
    val emoji: String,
    val name: String,
    val time: String,
    val done: Boolean,
    val color: String,
    val kind: String = "habit", // "habit" 또는 "todo"
    val counted: Boolean = true, // 위젯 위쪽의 달성률에 들어가는지(주간 루틴은 빠진다)
)

data class WidgetWeekDay(
    val label: String,
    val day: Int,
    val light: String,
    val today: Boolean,
)

/** Flutter가 보내는 위젯 데이터(JSON). 형식은 widget_snapshot_use_case.dart와 같다. */
data class WidgetSnapshot(
    val date: String,
    val pct: Int,
    val done: Int,
    val due: Int,
    val rest: Boolean,
    val streak: Int,
    val rows: List<WidgetRow>,
    val week: List<WidgetWeekDay>,
    val todos: List<WidgetRow> = emptyList(),
    val todoDone: Int = 0,
    val todoTotal: Int = 0,
    val dayStart: Int = 0,
) {
    /** 저장된 데이터가 오늘 것이 아니면 true (자정이 지났는데 아직 새로 만들지 못한 경우). */
    val isStale: Boolean get() = date != todayString(dayStart)

    /** 목록형 위젯 종류(KIND_ROUTINE 또는 KIND_TODO)에 맞는 행 전체. */
    fun rowsFor(kind: String): List<WidgetRow> = if (kind == KIND_TODO) todos else rows

    companion object {
        private const val TAG = "MyRoutineWidget"
        const val KIND_ROUTINE = "routine"
        const val KIND_TODO = "todo"

        /** 누른 뒤 저장이 끝나기를 기다리는 체크. 값은 "<완료 여부>|<누른 시각>"이고 Dart가 저장한 뒤 지운다. */
        fun pendingKey(row: WidgetRow) = "pending:${row.kind}:${row.id}"

        // 저장이 끝내 안 되면 이 시간 뒤에 저장된 값으로 돌아간다.
        private const val PENDING_MS = 10 * 60 * 1000L

        /** 저장된 데이터에 아직 저장 중인 체크를 겹쳐서 읽는다. */
        fun load(context: Context): WidgetSnapshot? {
            val prefs = HomeWidgetPlugin.getData(context)
            val s = parse(prefs.getString("snapshot", null)) ?: return null
            val now = System.currentTimeMillis()
            fun overlay(r: WidgetRow): WidgetRow {
                val parts = prefs.getString(pendingKey(r), null)?.split("|") ?: return r
                val at = parts.getOrNull(1)?.toLongOrNull() ?: return r
                return if (now - at in 0..PENDING_MS) r.copy(done = parts[0] == "true") else r
            }
            val rows = s.rows.map(::overlay)
            val todos = s.todos.map(::overlay)
            val done = s.done + rows.count { it.counted && it.done } - s.rows.count { it.counted && it.done }
            return s.copy(
                rows = rows,
                todos = todos,
                done = done,
                pct = if (s.due == 0) s.pct else Math.round(done * 100f / s.due),
                todoDone = todos.count { it.done },
            )
        }

        /** 하루 시작 시각(자정부터 분) 전까지는 전날로 친다. */
        fun todayString(dayStart: Int): String {
            val now = Calendar.getInstance().apply { add(Calendar.MINUTE, -dayStart) }
            return SimpleDateFormat("yyyy-MM-dd", Locale.US).format(now.time)
        }

        fun parse(json: String?): WidgetSnapshot? {
            if (json.isNullOrEmpty()) return null
            return try {
                val o = JSONObject(json)
                val rows = o.getJSONArray("rows")
                val week = o.getJSONArray("week")
                val todos = o.optJSONArray("todos")
                fun row(r: org.json.JSONObject) = WidgetRow(
                    id = r.getString("id"),
                    emoji = r.getString("emoji"),
                    name = r.getString("name"),
                    time = r.optString("time", ""),
                    done = r.getBoolean("done"),
                    color = r.optString("color", "#E3F7E8"),
                    kind = r.optString("kind", "habit"),
                    counted = r.optBoolean("counted", true),
                )
                WidgetSnapshot(
                    todos = if (todos == null) emptyList() else (0 until todos.length()).map { row(todos.getJSONObject(it)) },
                    todoDone = o.optInt("todoDone", 0),
                    todoTotal = o.optInt("todoTotal", 0),
                    dayStart = o.optInt("dayStart", 0),
                    date = o.getString("date"),
                    pct = o.getInt("pct"),
                    done = o.getInt("done"),
                    due = o.getInt("due"),
                    rest = o.getBoolean("rest"),
                    streak = o.getInt("streak"),
                    rows = (0 until rows.length()).map { row(rows.getJSONObject(it)) },
                    week = (0 until week.length()).map {
                        val d = week.getJSONObject(it)
                        WidgetWeekDay(
                            label = d.getString("label"),
                            day = d.getInt("day"),
                            light = d.getString("light"),
                            today = d.getBoolean("today"),
                        )
                    },
                )
            } catch (e: JSONException) {
                Log.e(TAG, "위젯 데이터를 읽지 못했다: ${e.message}", e)
                null
            }
        }
    }
}
