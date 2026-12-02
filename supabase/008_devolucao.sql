-- =====================================================================
-- Bilhetinho · 008 · Devolução automática de Pix
-- Cole no Supabase: SQL Editor > New query > Run (depois do 007).
--
-- Regras (quem aplica é a função "pix-refund"):
--   1. A banda tocou em "Não tenho" num pedido pago  -> devolve o Pix inteiro (comum ou fura-fila).
--   2. O evento acabou e um fura-fila pago ficou na fila sem tocar -> devolve o fura-fila.
--   O Pix comum (gorjeta) de um pedido que só não deu tempo de tocar fica com a banda.
-- =====================================================================

-- Novo estado do Pix de um pedido: devolvido.
alter table public.requests drop constraint if exists requests_tip_status_check;
alter table public.requests add constraint requests_tip_status_check
  check (tip_status in ('none', 'pending', 'paid', 'refunded'));

-- O que aconteceu com a devolução de cada pagamento.
alter table public.payments add column if not exists refund_status text;      -- approved, in_process
alter table public.payments add column if not exists refund_error  text;      -- último erro, se falhou
alter table public.payments add column if not exists refunded_at   timestamptz;

-- Para o /admin: devoluções feitas e as que falharam (para tentar de novo).
create or replace function public.admin_refunds()
returns table (request_id uuid, quando timestamptz, banda text, evento text, musica text, quem_pediu text,
               tipo text, valor numeric, situacao text, erro text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'sem_acesso'; end if;
  return query
  select r.id, coalesce(p.refunded_at, p.paid_at), b.name, e.name, r.song, r.from_name,
         case when r.ff then 'Fura-fila' else 'Pix' end, p.amount,
         case when p.status = 'refunded' then
                case when p.refund_status = 'in_process' then 'em andamento' else 'devolvido' end
              else 'falhou' end,
         p.refund_error
    from payments p
    join requests r on r.id = p.request_id
    join events   e on e.id = r.event_id
    join bands    b on b.id = e.band_id
   where p.status = 'refunded' or (p.status = 'approved' and p.refund_error is not null)
   order by 2 desc
   limit 200;
end $$;
revoke execute on function public.admin_refunds() from public, anon;
grant execute on function public.admin_refunds() to authenticated;

-- Conferência automática a cada 10 minutos (pega os fura-filas de eventos que acabaram
-- e tenta de novo devoluções que falharam, por exemplo por falta de saldo).
create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.unschedule('bilhetinho-devolucoes') where exists (select 1 from cron.job where jobname = 'bilhetinho-devolucoes');
select cron.schedule('bilhetinho-devolucoes', '*/10 * * * *', $$
  select net.http_post(
    url := 'https://thatkmubcagqtinxvked.supabase.co/functions/v1/pix-refund',
    headers := '{"Content-Type": "application/json"}'::jsonb,
    body := '{}'::jsonb
  );
$$);
