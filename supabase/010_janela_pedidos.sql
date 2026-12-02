-- =====================================================================
-- Bilhetinho · 010 · Janela de pedidos: abre 1 hora antes e fecha no fim
-- Cole no Supabase: SQL Editor > New query > Run (depois do 009).
--
-- Antes: abria 3 horas antes do início e fechava 1 hora depois do fim.
-- Agora: abre 1 hora antes do início e fecha na hora marcada para o fim.
-- Vale para os pedidos e para o Coração.
-- Aproveita para não contar fura-fila devolvido no limite por hora.
-- =====================================================================

create or replace function public.create_request(
  p_event uuid, p_song text, p_artist text, p_from text, p_mesa text,
  p_message text, p_tip int, p_ff boolean
) returns json
language plpgsql security definer set search_path = public as $$
declare
  e events; dup requests; r requests;
  v_tip int := greatest(coalesce(p_tip, 0), 0);
  v_ff boolean := coalesce(p_ff, false);
  inserted int;
begin
  if auth.uid() is null then raise exception 'precisa_login'; end if;
  select * into e from events where id = p_event;
  if not found then raise exception 'evento_nao_encontrado'; end if;
  if now() < e.starts_at - interval '1 hour' or now() > e.ends_at then
    raise exception 'evento_fechado';
  end if;
  if (select count(*) from requests where event_id = p_event and user_id = auth.uid()
        and created_at > now() - interval '10 minutes') >= 5 then
    raise exception 'muitos_pedidos';
  end if;

  -- Música já pedida: soma o voto em vez de duplicar.
  select * into dup from requests
   where event_id = p_event and status in ('fila','tocando') and norm(song) = norm(p_song)
   order by created_at limit 1;
  if found then
    if dup.status = 'tocando' then
      return json_build_object('action','playing','request_id',dup.id,'votes',dup.votes);
    end if;
    insert into votes (request_id, user_id) values (dup.id, auth.uid()) on conflict do nothing;
    get diagnostics inserted = row_count;
    if inserted = 0 then
      return json_build_object('action','already_voted','request_id',dup.id,'votes',dup.votes);
    end if;
    update requests set votes = votes + 1 where id = dup.id returning * into dup;
    return json_build_object('action','voted','request_id',dup.id,'votes',dup.votes);
  end if;

  -- Fura-fila: só quando a regra do evento é fura-fila, com valor e limite da banda.
  if v_ff and e.pix_mode <> 'furafila' then v_ff := false; end if;
  if v_ff then
    v_tip := e.ff_price;
    if (select count(*) from requests where event_id = p_event and ff and tip_status in ('pending', 'paid')
          and created_at > now() - interval '1 hour') >= e.ff_limit then
      raise exception 'furafila_esgotado';
    end if;
  elsif v_tip not in (0, 5, 10, 20) then
    raise exception 'valor_invalido';
  end if;

  insert into requests (event_id, user_id, song, artist, from_name, mesa, message,
                        tip, tip_status, mode, ff)
  values (p_event, auth.uid(), trim(p_song), trim(coalesce(p_artist,'')), trim(p_from),
          trim(coalesce(p_mesa,'')), trim(coalesce(p_message,'')),
          v_tip, case when v_tip > 0 then 'pending' else 'none' end, e.pix_mode, v_ff)
  returning * into r;
  insert into votes (request_id, user_id) values (r.id, auth.uid());
  return json_build_object('action','created','request_id',r.id,'votes',1,'tip',v_tip,'ff',v_ff);
end $$;


create or replace function public.heart_event_open(p_event uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from events e where e.id = p_event
    and now() between e.starts_at - interval '1 hour' and e.ends_at)
$$;
