// Bilhetinho · Edge Function "admin-delete-band"
// Exclui uma banda/DJ e tudo dela: eventos, pedidos, repertório, Coração (com as fotos),
// histórico de Pix e o login. Só um administrador pode chamar.
// Se a banda for a conta de um administrador, apaga os dados da banda e MANTÉM o login.
//
// "Enforce JWT verification": LIGADO (padrão).
// Corpo: { "band_id": "...", "confirm_name": "Nome da banda exatamente como cadastrado" }
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const norm = (s: string) => (s || "").normalize("NFD").replace(/[̀-ͯ]/g, "").trim().toLowerCase().replace(/\s+/g, " ");

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "metodo" }, 405);

  const url = Deno.env.get("SUPABASE_URL")!;
  const asUser = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
  });
  const { data: isAdmin } = await asUser.rpc("is_admin");
  if (isAdmin !== true) return json({ error: "sem_acesso" }, 403);

  let bandId = "", confirm = "";
  try { const b = await req.json(); bandId = String(b.band_id || ""); confirm = String(b.confirm_name || ""); } catch (_) { /* */ }
  if (!/^[0-9a-f-]{36}$/i.test(bandId)) return json({ error: "banda_invalida" }, 400);

  const db = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: band } = await db.from("bands").select("id, name").eq("id", bandId).maybeSingle();
  if (!band) return json({ error: "banda_nao_encontrada" }, 404);
  if (norm(confirm) !== norm(band.name)) return json({ error: "nome_nao_confere" }, 400);

  // 1. Fotos do Coração dos eventos da banda (ficam no Storage, fora das tabelas).
  const { data: evs } = await db.from("events").select("id").eq("band_id", bandId);
  const evIds = (evs ?? []).map((e) => e.id);
  let fotos = 0;
  if (evIds.length) {
    const { data: profs } = await db.from("heart_profiles").select("event_id, user_id").in("event_id", evIds).eq("has_photo", true);
    const paths = (profs ?? []).map((p) => `${p.event_id}/${p.user_id}/foto.jpg`);
    for (let i = 0; i < paths.length; i += 100) {
      const { data } = await db.storage.from("heart-photos").remove(paths.slice(i, i + 100));
      fotos += data?.length ?? 0;
    }
  }

  // 2. A banda e tudo que depende dela (eventos, pedidos, Pix, repertório, Coração).
  const { data: adm } = await db.from("admins").select("user_id").eq("user_id", bandId).maybeSingle();
  if (adm) {
    // Conta de administrador: apaga só a banda; o login (e o acesso ao /admin) continua.
    const { error } = await db.from("bands").delete().eq("id", bandId);
    if (error) return json({ error: "falhou", detalhe: error.message }, 500);
    return json({ ok: true, nome: band.name, eventos: evIds.length, fotos, login_mantido: true });
  }
  const { error } = await db.auth.admin.deleteUser(bandId);   // apaga o login; o resto vai em cascata
  if (error) {
    const { error: e2 } = await db.from("bands").delete().eq("id", bandId);  // ao menos os dados
    if (e2) return json({ error: "falhou", detalhe: error.message }, 500);
    return json({ ok: true, nome: band.name, eventos: evIds.length, fotos, login_mantido: true, aviso: error.message });
  }
  return json({ ok: true, nome: band.name, eventos: evIds.length, fotos, login_mantido: false });
});
