-- =====================================================================
-- Bilhetinho · 011 · /admin: resumo da banda antes de excluir
-- Cole no Supabase: SQL Editor > New query > Run (depois do 010).
-- A exclusão em si é feita pela função "admin-delete-band" (Edge Function).
-- =====================================================================

create or replace function public.admin_band_summary(p_band uuid)
returns table (nome text, email text, eventos int, pedidos int, pix_pagos int,
               repassar_banda numeric, pix_devolvidos int, fotos_coracao int, e_admin boolean)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not is_admin() then raise exception 'sem_acesso'; end if;
  return query
  select b.name, u.email::text,
         (select count(*)::int from public.events e where e.band_id = b.id),
         (select count(*)::int from public.requests r join public.events e on e.id = r.event_id where e.band_id = b.id),
         (select count(*)::int from public.payments p join public.requests r on r.id = p.request_id
            join public.events e on e.id = r.event_id where e.band_id = b.id and p.status = 'approved'),
         (select coalesce(sum(case when r.ff then round(r.tip * 0.80, 2) else r.tip::numeric end), 0)
            from public.payments p join public.requests r on r.id = p.request_id
            join public.events e on e.id = r.event_id where e.band_id = b.id and p.status = 'approved'),
         (select count(*)::int from public.payments p join public.requests r on r.id = p.request_id
            join public.events e on e.id = r.event_id where e.band_id = b.id and p.status = 'refunded'),
         (select count(*)::int from public.heart_profiles h join public.events e on e.id = h.event_id
            where e.band_id = b.id and h.has_photo),
         exists (select 1 from public.admins a where a.user_id = b.id)
    from public.bands b left join auth.users u on u.id = b.id
   where b.id = p_band;
end $$;
revoke execute on function public.admin_band_summary(uuid) from public, anon;
grant execute on function public.admin_band_summary(uuid) to authenticated;
