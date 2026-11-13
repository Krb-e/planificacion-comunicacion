// ============================================================
// Supabase Edge Function: generate-plan
// Genera contenidos con Gemini 2.5 Pro y los AGREGA (sin borrar) al mes.
// Secrets requeridos: GEMINI_API_KEY  (SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY los inyecta Supabase)
// ============================================================
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const OBJETIVOS = ["Alcance y reconocimiento","Engagement y comunidad","Educar y aportar valor","Conversión o venta"];
const FEED_TYPES = ["flyer","carrusel","reel"];       // feed = posteo/flyer, carrusel, reel
const MAXP: Record<string, number> = { flyer:1, carrusel:6, reel:1, stories:6, otro:1 };
const TYPE_LABEL: Record<string,string> = { reel:"Reel", carrusel:"Carrusel", flyer:"Posteo/Flyer", stories:"Stories", otro:"Otro" };
const MESES = ["","enero","febrero","marzo","abril","mayo","junio","julio","agosto","septiembre","octubre","noviembre","diciembre"];

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "method" }, 405);

  const SB_URL = Deno.env.get("SUPABASE_URL")!;
  const SB_SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const GEMINI_KEY = Deno.env.get("GEMINI_API_KEY");
  if (!GEMINI_KEY) return json({ error: "Falta GEMINI_API_KEY (cargala en Secrets de la función)" }, 500);

  const admin = createClient(SB_URL, SB_SERVICE, { auth: { persistSession: false } });

  // ---- Auth: solo equipo (cuenta Google en team_members) ----
  const authz = req.headers.get("Authorization") || "";
  const jwt = authz.replace(/^Bearer\s+/i, "");
  let email = "";
  try {
    const { data } = await admin.auth.getUser(jwt);
    email = (data?.user?.email || "").toLowerCase();
  } catch (_) { /* ignore */ }
  if (!email) return json({ error: "No autenticado (entrá con Google del equipo)" }, 401);
  const { data: member } = await admin.from("team_members").select("email,name,active").eq("email", email).eq("active", true).maybeSingle();
  if (!member) return json({ error: "Tu cuenta no está habilitada en el equipo" }, 403);
  const author = `IA · ${member.name || "Gemini"}`;

  // ---- Body ----
  const body = await req.json().catch(() => ({}));
  const { client_id, year, month, mode } = body as any;
  const guidance: string = (body?.guidance || "").toString().slice(0, 4000);
  if (!client_id || !year || !month || !mode) return json({ error: "faltan datos (client_id, year, month, mode)" }, 400);

  // ---- Cliente + plan (crea el mes si no existe) ----
  const { data: client } = await admin.from("clients").select("*").eq("id", client_id).maybeSingle();
  if (!client) return json({ error: "cliente inexistente" }, 404);

  let { data: plan } = await admin.from("plans").select("*").eq("client_id", client_id).eq("year", year).eq("month", month).maybeSingle();
  if (!plan) {
    const { data: np, error: pe } = await admin.from("plans").insert({ client_id, year, month }).select("*").single();
    if (pe) return json({ error: "no se pudo crear el mes: " + pe.message }, 500);
    plan = np;
  }

  const { data: pubs } = await admin.from("publications").select("id,date,type,status,title,copy,bajada").eq("plan_id", plan.id);
  const existing = pubs || [];
  const usedDays = new Set<number>(existing.filter(p => FEED_TYPES.includes(p.type)).map(p => +String(p.date).split("-")[2]));
  const existingFeed = existing.filter(p => FEED_TYPES.includes(p.type)).length;
  const existingStories = existing.filter(p => p.type === "stories").length;
  const existingReels = existing.filter(p => p.type === "reel").length;

  const feedBudget = parseInt(String(client.monthly_posts || "").replace(/\D/g, "")) || 12;
  const storiesBudget = parseInt(String(client.monthly_stories || "").replace(/\D/g, "")) || 8;

  // ---- Historial: los ÚLTIMOS 2 MESES del cliente (continuidad + no repetir) ----
  const prevMonths: { y: number; m: number }[] = [];
  for (let k = 1; k <= 2; k++) { let m = month - k, y = year; while (m <= 0) { m += 12; y -= 1; } prevMonths.push({ y, m }); }
  let prevSummary = "";
  try {
    const orExpr = prevMonths.map(p => `and(year.eq.${p.y},month.eq.${p.m})`).join(",");
    const { data: prevPlans } = await admin.from("plans")
      .select("id,year,month,brief_strategy,brief_focos").eq("client_id", client_id).or(orExpr);
    const prevPlanIds = (prevPlans || []).map(p => p.id);
    let prevPubs: any[] = [];
    if (prevPlanIds.length) {
      const { data } = await admin.from("publications")
        .select("plan_id,date,type,title,objective,copy").in("plan_id", prevPlanIds);
      prevPubs = data || [];
    }
    const lines: string[] = [];
    for (const pp of (prevPlans || []).sort((a, b) => (b.year - a.year) || (b.month - a.month))) {
      const items = prevPubs.filter(x => x.plan_id === pp.id);
      if (!items.length) continue;
      const est = pp.brief_strategy ? ` (estrategia: ${String(pp.brief_strategy).slice(0, 160)})` : "";
      lines.push(`· ${MESES[pp.month]} ${pp.year}${est}:`);
      items.slice(0, 25).forEach(x => {
        lines.push(`   - (${TYPE_LABEL[x.type] || x.type}) ${x.title || "sin título"}${x.objective ? ` · ${x.objective}` : ""}${x.copy ? ` · ${String(x.copy).slice(0, 80)}` : ""}`);
      });
    }
    prevSummary = lines.join("\n");
  } catch (_) { /* si falla el historial, se genera igual */ }

  // ---- Qué generar según el modo ----
  let want: { types: string[]; count: number; storiesCount: number; oneDate?: string; oneType?: string } =
    { types: [], count: 0, storiesCount: 0 };
  if (mode === "completa") {
    want.types = FEED_TYPES; want.count = Math.max(0, feedBudget - existingFeed); want.storiesCount = Math.max(0, storiesBudget - existingStories);
  } else if (mode === "feed") {
    want.types = ["flyer","carrusel"]; want.count = Math.max(0, feedBudget - existingFeed);
  } else if (mode === "reels") {
    want.types = ["reel"]; want.count = Math.max(0, (body?.count ?? Math.max(1, Math.round(feedBudget * 0.25))) - existingReels);
  } else if (mode === "stories") {
    want.storiesCount = Math.max(0, (body?.count ?? storiesBudget) - existingStories);
  } else if (mode === "one") {
    const t = String(body?.one?.type || "");
    const d = String(body?.one?.date || "");
    if (!t || !d) return json({ error: "para 1 contenido indicá fecha y tipo" }, 400);
    want.oneType = t; want.oneDate = d; want.types = [t]; want.count = t === "stories" ? 0 : 1; want.storiesCount = t === "stories" ? 1 : 0;
  } else return json({ error: "modo inválido" }, 400);

  const totalWanted = want.count + want.storiesCount + (want.oneType ? 0 : 0);
  if (totalWanted <= 0 && mode !== "one") return json({ ok: true, created_total: 0, note: "El mes ya cumple la cantidad presupuestada para ese modo." });

  // ---- Few-shot: estilo real del cliente (copys existentes) ----
  const samples = existing.filter(p => p.copy && p.copy.length > 20).slice(0, 3)
    .map(p => `- (${TYPE_LABEL[p.type] || p.type}) ${p.title || ""}: ${String(p.copy).slice(0, 240)}`).join("\n");

  // ---- Prompt ----
  const dim = new Date(year, month, 0).getDate();
  const sys = `Sos director creativo senior de Krab-e, una agencia de marketing digital. Escribís contenido de redes de nivel agencia para clientes reales: nada genérico, nada de relleno tipo "descubrí nuestros productos". Cada pieza tiene un ángulo propio, un motivo para existir y un CTA concreto cuando corresponde. Tono natural rioplatense/neutro profesional, sin clichés ni emojis excesivos. Respetás el brief y el estilo del cliente.`;

  const ctx = [
    `CLIENTE: ${client.name}`,
    client.industry && `RUBRO: ${client.industry}`,
    client.channels && `CANALES: ${client.channels}`,
    `MES: ${MESES[month]} ${year} (tiene ${dim} días)`,
    plan.brief_strategy && `BAJADA DE ESTRATEGIA GENERAL DEL MES: ${plan.brief_strategy}`,
    plan.brief_focos && `FOCOS DE COMUNICACIÓN DEL MES: ${plan.brief_focos}`,
    plan.brief_products && `PRODUCTOS / SERVICIOS A POTENCIAR: ${plan.brief_products}`,
    plan.brief_suggestions && `DATOS RELEVANTES (fechas clave, promos, lanzamientos, efemérides, restricciones): ${plan.brief_suggestions}`,
    guidance && `INDICACIONES EXTRA DEL CM: ${guidance}`,
    samples && `EJEMPLOS DE COPYS YA APROBADOS DE ESTE CLIENTE (imitá el estilo y el tono, no los repitas):\n${samples}`,
    prevSummary && `HISTORIAL DE LOS ÚLTIMOS 2 MESES DE ESTE CLIENTE (usalo para mantener continuidad de tono y de líneas de comunicación, y para NO repetir títulos, ángulos ni ideas ya usados; evolucioná la estrategia, no la copies):\n${prevSummary}`,
    usedDays.size && `DÍAS DE FEED YA OCUPADOS (no uses estos para feed): ${[...usedDays].sort((a,b)=>a-b).join(", ")}`,
  ].filter(Boolean).join("\n");

  let taskDesc = "";
  if (mode === "one") {
    taskDesc = `Generá EXACTAMENTE 1 contenido de tipo "${TYPE_LABEL[want.oneType!]}" para la fecha ${want.oneDate}.`;
  } else {
    const parts = [];
    if (want.count > 0) parts.push(`${want.count} publicaciones de feed usando SOLO estos tipos: ${want.types.filter(t=>t!=="stories").map(t=>TYPE_LABEL[t]).join(", ")} (mezclá los tipos de forma equilibrada)`);
    if (want.storiesCount > 0) parts.push(`${want.storiesCount} grupos de stories (cada grupo = una publicación tipo Stories con 3 a 5 frames)`);
    taskDesc = `Generá ${parts.join(" y ")}. Distribuí las fechas a lo largo del mes (preferentemente días de semana), sin amontonar y sin repetir días de feed ya ocupados.`;
  }

  const rules = `REGLAS DE SALIDA:
- Objetivo de cada publicación: uno EXACTO de esta lista: ${OBJETIVOS.join(" | ")}.
- "bajada": guía creativa para el diseñador (concepto visual, tono, qué mostrar). No es el copy.
- "copy": el caption real de la publicación (para feed/reel). Para stories, "copy" vacío.
- "pieces": para carrusel 3 a 6 slides (cada slide con su texto), para stories 3 a 5 frames, para flyer/reel 1 pieza. Cada pieza: {text: texto que va EN la pieza, reference: idea/refeencia visual para el DG}.
- "day": número de día del mes (1 a ${dim}) sugerido.
- Variá objetivos y ángulos entre piezas. Copys listos para publicar, específicos del cliente y del mes.
- Si hay historial de meses anteriores, NO repitas sus títulos, ángulos ni ideas: proponé enfoques nuevos que continúen y evolucionen la estrategia, respetando el tono ya establecido.`;

  const schema = {
    type: "object",
    properties: {
      items: {
        type: "array",
        items: {
          type: "object",
          properties: {
            type: { type: "string", enum: ["flyer","carrusel","reel","stories"] },
            day: { type: "integer" },
            title: { type: "string" },
            objective: { type: "string" },
            bajada: { type: "string" },
            copy: { type: "string" },
            pieces: { type: "array", items: { type: "object", properties: { text: { type: "string" }, reference: { type: "string" } }, required: ["text"] } },
          },
          required: ["type","title","objective","bajada","pieces"],
        },
      },
    },
    required: ["items"],
  };

  const prompt = `${ctx}\n\nTAREA:\n${taskDesc}\n\n${rules}\n\nDevolvé SOLO un JSON válido, sin texto extra, con esta forma exacta: {"items":[{"type":"flyer|carrusel|reel|stories","day":1,"title":"...","objective":"...","bajada":"...","copy":"...","pieces":[{"text":"...","reference":"..."}]}]}`;

  // ---- Llamada a Gemini 2.5 Pro ----
  const gUrl = `https://generativelanguage.googleapis.com/v1beta/models/gemini-3.6-flash:generateContent?key=${GEMINI_KEY}`;
  const gBody = {
    system_instruction: { parts: [{ text: sys }] },
    contents: [{ role: "user", parts: [{ text: prompt }] }],
    generationConfig: { temperature: 0.9, responseMimeType: "application/json" },
  };
  let gRes: Response | null = null;
  for (let attempt = 0; attempt < 4; attempt++) {
    gRes = await fetch(gUrl, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(gBody) });
    if (gRes.ok) break;
    if (gRes.status === 503 || gRes.status === 429) { await new Promise(r => setTimeout(r, 1500 * (attempt + 1))); continue; }
    break;
  }
  if (!gRes || !gRes.ok) {
    const t = gRes ? await gRes.text() : "";
    return json({ error: "Gemini respondió error", detail: t.slice(0, 500) }, 502);
  }
  const gData = await gRes.json();
  let items: any[] = [];
  try {
    const txt = gData.candidates?.[0]?.content?.parts?.[0]?.text || "{}";
    items = (JSON.parse(txt).items) || [];
  } catch (e) {
    return json({ error: "No se pudo parsear la respuesta de Gemini" }, 502);
  }

  // ---- Post-proceso: clamp a lo presupuestado + asignar fechas libres ----
  const isStories = (t: string) => t === "stories";
  let feedItems = items.filter(i => FEED_TYPES.includes(i.type));
  let storyItems = items.filter(i => isStories(i.type));
  if (mode === "one") { feedItems = items.filter(i => i.type === want.oneType).slice(0, want.oneType==="stories"?0:1); storyItems = items.filter(i => i.type==="stories").slice(0, want.oneType==="stories"?1:0); }
  else { feedItems = feedItems.slice(0, want.count); storyItems = storyItems.slice(0, want.storiesCount); }

  const freeFeedDay = (pref?: number) => {
    const isWeekday = (d: number) => { const wd = new Date(year, month-1, d).getDay(); return wd !== 0 && wd !== 6; };
    if (pref && pref>=1 && pref<=dim && !usedDays.has(pref)) { usedDays.add(pref); return pref; }
    for (let d=1; d<=dim; d++) if (!usedDays.has(d) && isWeekday(d)) { usedDays.add(d); return d; }
    for (let d=1; d<=dim; d++) if (!usedDays.has(d)) { usedDays.add(d); return d; }
    return ((pref||1));
  };
  const pad = (n: number) => String(n).padStart(2, "0");

  const toInsert: any[] = [];
  const mkDate = (item: any, feed: boolean) => {
    if (mode === "one" && want.oneDate) return want.oneDate;
    const d = feed ? freeFeedDay(item.day) : (item.day && item.day>=1 && item.day<=dim ? item.day : (1 + Math.floor(Math.random()*dim)));
    return `${year}-${pad(month)}-${pad(d)}`;
  };

  for (const it of [...feedItems, ...storyItems]) {
    const type = ["flyer","carrusel","reel","stories"].includes(it.type) ? it.type : "flyer";
    const feed = FEED_TYPES.includes(type);
    const date = mkDate(it, feed);
    const objective = OBJETIVOS.includes(it.objective) ? it.objective : OBJETIVOS[0];
    const cap = MAXP[type] || 1;
    const rawPieces = Array.isArray(it.pieces) && it.pieces.length ? it.pieces : [{ text: "", reference: "" }];
    const pieces = rawPieces.slice(0, cap);
    toInsert.push({ type, date, title: (it.title||"").slice(0,180), objective, bajada: (it.bajada||"").slice(0,2000),
      copy: type==="stories" ? "" : (it.copy||"").slice(0,3000), pieces });
  }

  // ---- Insertar publicaciones + piezas + historial ----
  let created = 0;
  for (const p of toInsert) {
    const { data: pub, error: e1 } = await admin.from("publications").insert({
      plan_id: plan.id, date: p.date, type: p.type, title: p.title, objective: p.objective,
      bajada: p.bajada, copy: p.copy, status: "listo_disenar",
    }).select("id").single();
    if (e1 || !pub) continue;
    const rows = p.pieces.map((pc: any, idx: number) => ({
      publication_id: pub.id, idx: idx+1, text: (pc.text||"").slice(0,2000), reference: (pc.reference||"").slice(0,1000),
    }));
    if (rows.length) await admin.from("pieces").insert(rows);
    await admin.from("status_history").insert({ publication_id: pub.id, from_status: null, to_status: "listo_disenar", author });
    created++;
  }

  return json({ ok: true, created_total: created, created_feed: feedItems.length, created_stories: storyItems.length,
    month: `${MESES[month]} ${year}`, client: client.name });
});
