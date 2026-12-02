// Bilhetinho · Edge Function "pix-refund"
// Devolve Pix seguindo SÓ as regras abaixo. Por isso pode ser chamada por qualquer um
// (palco, painel /admin ou a conferência automática): quem chama não escolhe o que devolver.
//   1. Pedido pago marcado como "Não tenho"            -> devolve tudo.
//   2. Fura-fila pago, ainda na fila, evento já acabou -> devolve.
// Corpo opcional: { "request_id": "..." } para olhar só um pedido.
//
// IMPORTANTE: "Enforce JWT verification" DESLIGADO (a conferência automática chama sem login).
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const token = Deno.env.get("MP_ACCESS_TOKEN");
  if (!token) return json({ error: "pix_nao_configurado" }, 503);

  let only = "";
  try { only = String((await req.json())?.request_id || ""); } catch (_) { /* sem corpo */ }
  if (only && !/^[0-9a-f-]{36}$/i.test(only)) return json({ error: "pedido_invalido" }, 400);

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  let q = db.from("requests").select("id, status, ff, events!inner(ends_at)").eq("tip_status", "paid").limit(50);
  if (only) q = q.eq("id", only);
  const { data: paid, error } = await q;
  if (error) return json({ error: error.message }, 500);

  const now = Date.now();
  const due = (paid ?? []).filter((r: any) =>
    r.status === "nao" || (r.ff && r.status === "fila" && new Date(r.events.ends_at).getTime() < now));

  const out: unknown[] = [];
  for (const r of due) {
    const { data: pay } = await db.from("payments").select("id").eq("request_id", r.id).eq("status", "approved")
      .order("paid_at", { ascending: false }).limit(1).maybeSingle();
    if (!pay) continue;

    const res = await fetch(`https://api.mercadopago.com/v1/payments/${pay.id}/refunds`, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`, "Content-Type": "application/json",
        "X-Idempotency-Key": `bilhetinho-refund-${pay.id}`,   // a mesma chave nunca devolve duas vezes
        "X-Render-In-Process-Refunds": "true",
      },
      body: "{}",                                              // vazio = devolução total
    });
    const mp = await res.json().catch(() => ({}));
    const already = JSON.stringify(mp).includes("4296") || /already.?refunded/i.test(mp?.message ?? "");

    if ((res.ok && ["approved", "in_process"].includes(mp.status)) || already) {
      await db.from("payments").update({
        status: "refunded", refund_status: already ? "approved" : mp.status,
        refunded_at: new Date().toISOString(), refund_error: null,
      }).eq("id", pay.id);
      await db.from("requests").update({ tip_status: "refunded" }).eq("id", r.id).eq("tip_status", "paid");
      out.push({ request_id: r.id, ok: true });
    } else {
      const msg = String(mp?.message ?? mp?.error ?? `HTTP ${res.status}`).slice(0, 200);
      console.error("Devolução recusada:", pay.id, res.status, JSON.stringify(mp));
      await db.from("payments").update({ refund_error: msg }).eq("id", pay.id);
      out.push({ request_id: r.id, ok: false, erro: msg });
    }
  }
  return json({ checados: due.length, resultado: out });
});
