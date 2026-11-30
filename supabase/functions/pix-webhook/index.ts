// Bilhetinho · Edge Function "pix-webhook"
// O Mercado Pago chama este endereço quando um pagamento muda de situação.
// Não confiamos no que vem no aviso: buscamos o pagamento direto no Mercado Pago
// e só então marcamos o pedido como pago.
//
// IMPORTANTE: esta função precisa estar com "Enforce JWT verification" DESLIGADO,
// porque quem chama é o Mercado Pago, não um usuário logado.
import { createClient } from "jsr:@supabase/supabase-js@2";

Deno.serve(async (req) => {
  const token = Deno.env.get("MP_ACCESS_TOKEN");
  if (!token) return new Response("sem token", { status: 503 });

  // O id pode vir no corpo ({ data: { id } }) ou na URL (?data.id=... ou ?id=...&topic=payment).
  const u = new URL(req.url);
  let id = u.searchParams.get("data.id") ?? (u.searchParams.get("topic") === "payment" ? u.searchParams.get("id") : null);
  let type = u.searchParams.get("type") ?? u.searchParams.get("topic") ?? "";
  if (req.method === "POST") {
    try {
      const b = await req.json();
      id = id ?? (b?.data?.id ? String(b.data.id) : null);
      type = type || b?.type || b?.topic || "";
    } catch (_) { /* sem corpo */ }
  }
  if (!id || (type && type !== "payment")) return new Response("ignorado", { status: 200 });
  if (!/^\d+$/.test(id)) return new Response("id invalido", { status: 200 });

  const res = await fetch(`https://api.mercadopago.com/v1/payments/${id}`, { headers: { Authorization: `Bearer ${token}` } });
  if (!res.ok) return new Response("mp indisponivel", { status: 502 }); // o Mercado Pago tenta de novo
  const mp = await res.json();

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: pay } = await db.from("payments").select("*").eq("id", String(mp.id)).maybeSingle();
  if (!pay || mp.external_reference !== pay.request_id) return new Response("desconhecido", { status: 200 });

  if (mp.status === "approved" && Number(mp.transaction_amount) >= Number(pay.amount)) {
    await db.from("payments").update({ status: "approved", paid_at: new Date().toISOString(),
      net: mp.transaction_details?.net_received_amount ?? null }).eq("id", pay.id);
    await db.from("requests").update({ tip_status: "paid" }).eq("id", pay.request_id).eq("tip_status", "pending");
  } else if (mp.status && mp.status !== pay.status) {
    await db.from("payments").update({ status: mp.status }).eq("id", pay.id);
  }
  return new Response("ok", { status: 200 });
});
