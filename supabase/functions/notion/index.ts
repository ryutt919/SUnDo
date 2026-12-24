// 노션 로그인(OAuth)과 토큰 갱신을 맡는 서버 함수. 할 일 데이터는 다루지 않는다(앱이 노션과 직접 통신한다).
//   POST /notion/start       로그인한 사용자의 노션 로그인 주소를 만든다
//   GET  /notion/callback    노션이 돌려보내는 주소. 코드를 그대로 앱에 넘긴다
//   POST /notion/finish      앱이 받은 코드를 토큰으로 바꾼다. 로그인을 시작한 사용자만 끝낼 수 있다
//   POST /notion/token       유효한 접근 토큰을 준다. { stale }이 저장된 토큰과 같으면 갱신한다
//   POST /notion/disconnect  토큰을 지운다
// callback은 로그인 없이 불리므로 verify_jwt를 끄고, 나머지는 여기서 직접 사용자를 확인한다.
import { createClient } from "npm:@supabase/supabase-js@2";

const url = Deno.env.get("SUPABASE_URL")!;
const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const clientId = Deno.env.get("NOTION_CLIENT_ID") ?? "";
const clientSecret = Deno.env.get("NOTION_CLIENT_SECRET") ?? "";
const redirectUri = `${url}/functions/v1/notion/callback`;
const appLink = "com.sundo.myroutine://login-callback";
const stateMinutes = 10;

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const text = (body: string, status = 200) =>
  new Response(body, { status, headers: { "Content-Type": "text/plain; charset=utf-8" } });

async function notionOauth(path: string, body: Record<string, string>) {
  const res = await fetch(`https://api.notion.com/v1/oauth/${path}`, {
    method: "POST",
    headers: {
      Authorization: `Basic ${btoa(`${clientId}:${clientSecret}`)}`,
      "Content-Type": "application/json",
      "Notion-Version": "2026-03-11",
    },
    body: JSON.stringify(body),
  });
  return { ok: res.ok, status: res.status, data: await res.json().catch(() => ({})) };
}

const tokenRow = (d: Record<string, unknown>) => ({
  access_token: d.access_token as string,
  ...(d.refresh_token ? { refresh_token: d.refresh_token as string } : {}),
  expires_at: typeof d.expires_in === "number" ? new Date(Date.now() + d.expires_in * 1000).toISOString() : null,
  refresh_lock: null,
  updated_at: new Date().toISOString(),
});

async function start(userId: string, port: number | null) {
  if (!clientId || !clientSecret) return json({ error: "not_configured" }, 503);
  await admin.from("notion_oauth_states").delete().eq("user_id", userId);
  const state = crypto.randomUUID() + crypto.randomUUID();
  const { error } = await admin.from("notion_oauth_states").insert({ state, user_id: userId, port });
  if (error) throw error;
  const q = new URLSearchParams({
    client_id: clientId, response_type: "code", owner: "user", redirect_uri: redirectUri, state,
  });
  return json({ url: `https://api.notion.com/v1/oauth/authorize?${q}` });
}

const expired = (createdAt: string) => Date.now() - Date.parse(createdAt) > stateMinutes * 60_000;

/** 여기서 바로 연결하지 않는다. 남이 보낸 로그인 링크를 누른 사람의 노션이 그 남의 계정에 붙는 일을 막기 위해서다. */
async function callback(params: URLSearchParams) {
  const state = params.get("state") ?? "";
  const { data: row } = await admin.from("notion_oauth_states").select().eq("state", state).maybeSingle();
  if (!row || expired(row.created_at)) {
    return text("연결 시간이 지났어요. 루티닝에서 노션 연결을 다시 시작해 주세요.", 400);
  }
  // `code`라는 이름은 앱의 로그인 라이브러리가 자기 것으로 처리하므로 쓰지 않는다.
  const q = new URLSearchParams({ notion_state: state });
  const code = params.get("code");
  if (code) q.set("notion_code", code);
  else q.set("notion_error", "cancelled");
  const target = row.port ? `http://127.0.0.1:${row.port}/` : appLink;
  return new Response(null, { status: 302, headers: { Location: `${target}?${q}` } });
}

async function finish(userId: string, state: string, code: string) {
  const { data: row } = await admin.from("notion_oauth_states").delete()
    .eq("state", state).eq("user_id", userId).select().maybeSingle();
  if (!row || expired(row.created_at)) return json({ error: "expired" }, 400);
  const r = await notionOauth("token", { grant_type: "authorization_code", code, redirect_uri: redirectUri });
  if (!r.ok) {
    console.error("코드 교환 실패", r.status, r.data.error);
    return json({ error: "exchange_failed" }, 502);
  }
  const { error } = await admin.from("notion_connections").upsert({
    user_id: userId,
    refresh_token: null,
    ...tokenRow(r.data),
    workspace_name: r.data.workspace_name ?? null,
  });
  if (error) throw error;
  return json({ workspace: r.data.workspace_name ?? null });
}

const connection = async (userId: string) => {
  const { data, error } = await admin.from("notion_connections").select().eq("user_id", userId).maybeSingle();
  if (error) throw error;
  return data;
};

/** 갱신 토큰은 한 번 쓰면 바뀐다. 두 기기가 동시에 갱신하면 연결이 끊길 수 있어 잠금을 잡은 쪽만 갱신한다. */
async function token(userId: string, stale?: string) {
  for (let i = 0; i < 8; i++) {
    const c = await connection(userId);
    if (!c) return json({ error: "not_connected" }, 409);
    const current = json({ token: c.access_token, workspace: c.workspace_name });
    const expiring = c.expires_at && Date.parse(c.expires_at) - Date.now() < 5 * 60_000;
    if (c.access_token !== stale && !(expiring && c.refresh_token)) return current;
    if (!c.refresh_token) {
      // 갱신할 수 없는 토큰이 거절됐다. 다시 로그인해야 한다.
      await admin.from("notion_connections").delete().eq("user_id", userId).eq("access_token", c.access_token);
      return json({ error: "not_connected" }, 409);
    }
    const now = Date.now();
    const { data: locked } = await admin.from("notion_connections")
      .update({ refresh_lock: new Date(now + 20_000).toISOString() })
      .eq("user_id", userId).eq("access_token", c.access_token)
      .or(`refresh_lock.is.null,refresh_lock.lt.${new Date(now).toISOString()}`)
      .select();
    if (!locked?.length) {
      await new Promise((r) => setTimeout(r, 1000));
      continue;
    }
    const r = await notionOauth("token", { grant_type: "refresh_token", refresh_token: c.refresh_token });
    if (r.ok) {
      const { error } = await admin.from("notion_connections").update(tokenRow(r.data)).eq("user_id", userId);
      if (error) throw error;
      return json({ token: r.data.access_token, workspace: c.workspace_name });
    }
    console.error("토큰 갱신 실패", r.status, r.data.error);
    if (r.data.error === "invalid_grant") {
      await admin.from("notion_connections").delete().eq("user_id", userId).eq("access_token", c.access_token);
      return json({ error: "not_connected" }, 409);
    }
    await admin.from("notion_connections").update({ refresh_lock: null }).eq("user_id", userId);
    return json({ error: "refresh_failed" }, 502);
  }
  return json({ error: "busy" }, 503);
}

async function disconnect(userId: string) {
  const c = await connection(userId);
  // 노션 쪽 권한 취소는 실패해도 우리 토큰은 지운다.
  if (c) await notionOauth("revoke", { token: c.access_token }).catch((e) => console.error("권한 취소 실패", e));
  const { error } = await admin.from("notion_connections").delete().eq("user_id", userId);
  if (error) throw error;
  return json({ ok: true });
}

Deno.serve(async (req) => {
  try {
    const u = new URL(req.url);
    const action = u.pathname.split("/").filter(Boolean).pop();
    if (req.method === "GET" && action === "callback") return await callback(u.searchParams);
    if (req.method !== "POST") return json({ error: "not_found" }, 404);

    const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer /, "");
    const { data } = await admin.auth.getUser(jwt);
    if (!data.user) return json({ error: "unauthorized" }, 401);
    const id = data.user.id;
    const body = await req.json().catch(() => ({}));
    switch (action) {
      case "start": return await start(id, Number.isInteger(body.port) ? body.port : null);
      case "finish": return await finish(id, String(body.state ?? ""), String(body.code ?? ""));
      case "token": return await token(id, typeof body.stale === "string" ? body.stale : undefined);
      case "disconnect": return await disconnect(id);
      default: return json({ error: "not_found" }, 404);
    }
  } catch (e) {
    console.error("처리 실패", e);
    return json({ error: "server_error" }, 500);
  }
});
