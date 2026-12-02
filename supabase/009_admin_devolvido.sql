-- =====================================================================
-- Bilhetinho · 009 · /admin: valor devolvido por evento
-- Cole no Supabase: SQL Editor > New query > Run (depois do 008).
-- O resumo financeiro passa a mostrar também o que foi devolvido, e lista
-- os eventos em que todos os Pix foram devolvidos.
-- =====================================================================

drop function if exists public.admin_finance();
create function public.admin_finance()
returns table (event_id uuid, dia date, banda text, evento text, pix_pagos int,
               publico_pagou numeric, repassar_banda numeric, taxa_mercado_pago numeric, fica_para_o_app numeric,
               pix_devolvidos int, devolvido numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'sem_acesso'; end if;
  return query
  select e.id,
         (e.starts_at at time zone 'America/Sao_Paulo')::date,
         b.name, e.name,
         (count(*) filter (where p.status = 'approved'))::int,
         coalesce(sum(p.amount) filter (where p.status = 'approved'), 0),
         coalesce(sum(case when r.ff then round(r.tip * 0.80, 2) else r.tip::numeric end) filter (where p.status = 'approved'), 0),
         coalesce(sum(p.amount - coalesce(p.net, round(p.amount * 0.9901, 2))) filter (where p.status = 'approved'), 0),
         coalesce(sum(coalesce(p.net, round(p.amount * 0.9901, 2))) filter (where p.status = 'approved'), 0)
           - coalesce(sum(case when r.ff then round(r.tip * 0.80, 2) else r.tip::numeric end) filter (where p.status = 'approved'), 0),
         (count(*) filter (where p.status = 'refunded'))::int,
         coalesce(sum(p.amount) filter (where p.status = 'refunded'), 0)
    from payments p
    join requests r on r.id = p.request_id
    join events   e on e.id = r.event_id
    join bands    b on b.id = e.band_id
   where p.status in ('approved', 'refunded')
   group by e.id, b.name
   order by 2 desc, 3;
end $$;
revoke execute on function public.admin_finance() from public, anon;
grant execute on function public.admin_finance() to authenticated;
