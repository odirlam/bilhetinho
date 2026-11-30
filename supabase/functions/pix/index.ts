// Bilhetinho · Edge Function "pix"
// Gera (ou devolve, se já existe) a cobrança Pix de um pedido no Mercado Pago.
// O celular chama com { request_id }. O valor é calculado AQUI, nunca vem do celular.
//
// Segredo necessário (Supabase > Edge Functions > Secrets): MP_ACCESS_TOKEN
// SUPABASE_URL, SUPABASE_ANON_KEY e SUPABASE_SERVICE_ROLE_KEY o Supabase já fornece.
import { createClient } from "jsr:@supabase/supabase-js@2";

const SERVICE_FEE = 0.10;   // taxa de serviço paga pelo público (Pix comum)
const EXPIRA_MIN = 30;      // o QR vale 30 minutos

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

// Data no formato que o Mercado Pago aceita, no horário de Brasília: 2026-12-05T22:30:00.000-03:00
function mpDate(d: Date) {
  const br = new Date(d.getTime() - 3 * 3600e3);
  return br.toISOString().replace("Z", "-03:00");
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "metodo" }, 405);

  const token = Deno.env.get("MP_ACCESS_TOKEN");
  if (!token) return json({ error: "pix_nao_configurado" }, 503);

  const url = Deno.env.get("SUPABASE_URL")!;
  const auth = req.headers.get("Authorization") ?? "";
  const asUser = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: auth } } });
  const { data: { user } } = await asUser.auth.getUser();
  if (!user) return json({ error: "precisa_login" }, 401);

  let requestId = "";
  try { requestId = String((await req.json()).request_id || ""); } catch (_) { /* corpo inválido */ }
  if (!/^[0-9a-f-]{36}$/i.test(requestId)) return json({ error: "pedido_invalido" }, 400);

  const db = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: r } = await db.from("requests").select("id, user_id, song, tip, ff, tip_status, events(name)").eq("id", requestId).maybeSingle();
  if (!r || r.user_id !== user.id) return json({ error: "pedido_invalido" }, 404);
  if (r.tip_status === "paid") return json({ status: "approved" });
  if (r.tip_status !== "pending" || !r.tip) return json({ error: "sem_pix" }, 400);

  // Já existe um QR válido? Devolve o mesmo (a pessoa pode fechar e abrir de novo).
  const { data: open } = await db.from("payments").select("*").eq("request_id", r.id).eq("status", "pending")
    .gt("expires_at", new Date(Date.now() + 60e3).toISOString()).order("created_at", { ascending: false }).limit(1).maybeSingle();
  if (open) return json({ status: "pending", amount: open.amount, qr_code: open.qr_code, qr_base64: open.qr_base64, expires_at: open.expires_at });

  const amount = r.ff ? Number(r.tip) : Math.round(r.tip * (1 + SERVICE_FEE) * 100) / 100;
  const expires = new Date(Date.now() + EXPIRA_MIN * 60e3);
  const evName = (r as any).events?.name ?? "";
  const res = await fetch("https://api.mercadopago.com/v1/payments", {
    method: "POST",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json", "X-Idempotency-Key": crypto.randomUUID() },
    body: JSON.stringify({
      transaction_amount: amount,
      description: `Bilhetinho: ${r.ff ? "fura-fila" : "Pix"} ${r.song}`.slice(0, 120),
      statement_descriptor: "BILHETINHO",
      payment_method_id: "pix",
      payer: { email: `pedido.${r.id.slice(0, 8)}@bilhetinhoapp.com.br` },
      external_reference: r.id,
      notification_url: `${url}/functions/v1/pix-webhook`,
      date_of_expiration: mpDate(expires),
      metadata: { request_id: r.id, evento: evName },
    }),
  });
  const mp = await res.json().catch(() => ({}));
  const tx = mp?.point_of_interaction?.transaction_data;
  if (!res.ok || !mp.id || !tx?.qr_code) {
    console.error("Mercado Pago recusou:", res.status, JSON.stringify(mp));
    return json({ error: "mp_erro", detalhe: mp?.message ?? `HTTP ${res.status}` }, 502);
  }

  await db.from("payments").insert({
    id: String(mp.id), request_id: r.id, user_id: user.id, amount,
    status: mp.status ?? "pending", qr_code: tx.qr_code, qr_base64: tx.qr_code_base64, expires_at: expires.toISOString(),
  });
  return json({ status: "pending", amount, qr_code: tx.qr_code, qr_base64: tx.qr_code_base64, expires_at: expires.toISOString() });
});
