-- =====================================================================
-- BARBEARIA · BANCO DE DADOS (Supabase / Postgres)
-- Rode este arquivo inteiro, uma vez, no SQL Editor do Supabase.
--
-- Princípios de segurança:
--  * Todas as tabelas têm RLS (regras de acesso) ligadas.
--  * Visitantes NÃO leem nenhuma tabela. Só chamam 5 funções públicas,
--    que validam tudo no servidor e nunca devolvem telefones de clientes.
--  * Só usuários cadastrados na tabela "admins" (o barbeiro) veem a agenda.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. CONFIGURAÇÃO (uma linha só; o barbeiro pode editar pelo painel do Supabase)
-- ---------------------------------------------------------------------
create table public.config (
  id                         int primary key default 1 check (id = 1),
  nome                       text not null default 'Barbearia',
  endereco                   text not null default '',
  whatsapp_barbeiro          text not null default '5537991626434',
  fuso                       text not null default 'America/Sao_Paulo',
  abre                       time not null default '09:00',
  fecha                      time not null default '19:00',
  almoco_ini                 time default '12:00',
  almoco_fim                 time default '13:00',
  dias_semana                int[] not null default '{2,3,4,5,6}', -- 0=dom 1=seg ... 6=sáb
  passo_min                  int not null default 30  check (passo_min between 5 and 60),
  antecedencia_min           int not null default 60  check (antecedencia_min >= 0),
  dias_a_frente              int not null default 21  check (dias_a_frente between 1 and 120),
  lembrete_horas             int not null default 3   check (lembrete_horas between 1 and 48),
  cancelamento_limite_horas  int not null default 2   check (cancelamento_limite_horas >= 0),
  max_agendamentos_por_tel   int not null default 2   check (max_agendamentos_por_tel >= 1)
);
insert into public.config default values;

-- ---------------------------------------------------------------------
-- 2. SERVIÇOS
-- ---------------------------------------------------------------------
create table public.servicos (
  id             serial primary key,
  nome           text not null,
  duracao_min    int  not null check (duracao_min between 5 and 480),
  preco_centavos int  not null check (preco_centavos >= 0),
  ativo          boolean not null default true,
  ordem          int not null default 0
);
insert into public.servicos (nome, duracao_min, preco_centavos, ordem) values
  ('Corte',          30, 6000, 1),
  ('Barba',          15, 3500, 2),
  ('Corte + Barba',  45, 9500, 3),
  ('Relaxamento',    90, 9000, 4),
  ('Selagem',        90, 9000, 5);

-- ---------------------------------------------------------------------
-- 3. QUEM É ADMINISTRADOR (o barbeiro)
-- ---------------------------------------------------------------------
create table public.admins (
  user_id uuid primary key references auth.users on delete cascade
);

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;

-- ---------------------------------------------------------------------
-- 4. AGENDAMENTOS
-- ---------------------------------------------------------------------
create type public.status_ag as enum ('marcado', 'confirmado', 'concluido', 'faltou', 'cancelado');

create table public.agendamentos (
  id              uuid primary key default gen_random_uuid(),
  servico_id      int  not null references public.servicos,
  cliente_nome    text not null check (char_length(cliente_nome) between 2 and 60),
  cliente_tel     text not null check (cliente_tel ~ '^55[1-9][0-9][0-9]{8,9}$'),
  inicio          timestamptz not null,
  fim             timestamptz not null,
  status          public.status_ag not null default 'marcado',
  cancelado_por   text check (cancelado_por in ('cliente', 'barbeiro')),
  token           uuid not null default gen_random_uuid() unique, -- link secreto do cliente
  origem          text not null default 'site' check (origem in ('site', 'barbeiro')),
  aceita_whatsapp boolean not null default true,
  criado_em       timestamptz not null default now(),
  check (fim > inicio),
  -- Trava definitiva contra dois agendamentos no mesmo horário,
  -- mesmo que duas pessoas cliquem no mesmo segundo.
  constraint sem_sobreposicao exclude using gist (tstzrange(inicio, fim, '[)') with &&)
    where (status <> 'cancelado')
);
create index agendamentos_inicio_idx on public.agendamentos (inicio);
create index agendamentos_tel_idx    on public.agendamentos (cliente_tel);

-- ---------------------------------------------------------------------
-- 5. BLOQUEIOS (folgas, compromissos, feriados)
-- ---------------------------------------------------------------------
create table public.bloqueios (
  id        uuid primary key default gen_random_uuid(),
  inicio    timestamptz not null,
  fim       timestamptz not null,
  motivo    text not null default '' check (char_length(motivo) <= 80),
  criado_em timestamptz not null default now(),
  check (fim > inicio)
);
create index bloqueios_inicio_idx on public.bloqueios (inicio);

-- ---------------------------------------------------------------------
-- 6. FILA DE MENSAGENS DO WHATSAPP
-- Cada agendamento gera aqui as mensagens a enviar. Enquanto a API do
-- WhatsApp não estiver ligada, elas só ficam registradas.
-- ---------------------------------------------------------------------
create type public.tipo_msg   as enum ('confirmacao', 'aviso_barbeiro', 'lembrete', 'cancelamento');
create type public.status_msg as enum ('pendente', 'enviando', 'enviada', 'erro', 'cancelada');

create table public.mensagens (
  id             bigserial primary key,
  agendamento_id uuid not null references public.agendamentos on delete cascade,
  tipo           public.tipo_msg not null,
  destino        text not null,
  enviar_em      timestamptz not null default now(),
  status         public.status_msg not null default 'pendente',
  tentativas     int not null default 0,
  travada_em     timestamptz,
  erro           text,
  wa_message_id  text,
  enviada_em     timestamptz,
  criado_em      timestamptz not null default now()
);
create index mensagens_fila_idx on public.mensagens (status, enviar_em);
create index mensagens_wa_idx   on public.mensagens (wa_message_id);

-- ---------------------------------------------------------------------
-- 7. TENTATIVAS DE AGENDAMENTO (limite contra robôs; o IP fica embaralhado)
-- ---------------------------------------------------------------------
create table public.tentativas_agendamento (
  id        bigserial primary key,
  ip_hash   text not null,
  criado_em timestamptz not null default now()
);
create index tentativas_ip_idx on public.tentativas_agendamento (ip_hash, criado_em);

-- =====================================================================
-- FUNÇÕES AUXILIARES (internas, não ficam expostas ao público)
-- =====================================================================
create or replace function public.min_do_dia(t time) returns int
language sql immutable set search_path = '' as $$
  select (extract(hour from t) * 60 + extract(minute from t))::int;
$$;

create or replace function public.normalizar_tel(p text) returns text
language sql immutable set search_path = '' as $$
  -- tira tudo que não é número e zeros na frente ("037...", "0 xx 37...")
  select case when length(d) in (10, 11) then '55' || d else d end
  from (select ltrim(regexp_replace(coalesce(p, ''), '\D', '', 'g'), '0') as d) x;
$$;

create or replace function public.periodo_ocupado(p_ini timestamptz, p_fim timestamptz)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.agendamentos a
                  where a.status <> 'cancelado'
                    and tstzrange(a.inicio, a.fim, '[)') && tstzrange(p_ini, p_fim, '[)'))
      or exists (select 1 from public.bloqueios b
                  where tstzrange(b.inicio, b.fim, '[)') && tstzrange(p_ini, p_fim, '[)'));
$$;

-- =====================================================================
-- FUNÇÕES PÚBLICAS (as únicas que um visitante pode chamar)
-- =====================================================================

-- Dados para montar a tela do cliente: nome, dias de funcionamento, serviços.
create or replace function public.info_publica() returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'nome', c.nome,
    'endereco', c.endereco,
    'dias_semana', c.dias_semana,
    'dias_a_frente', c.dias_a_frente,
    'hoje', (now() at time zone c.fuso)::date,
    'cancelamento_limite_horas', c.cancelamento_limite_horas,
    'servicos', (select coalesce(json_agg(json_build_object(
                    'id', s.id, 'nome', s.nome,
                    'duracao_min', s.duracao_min, 'preco_centavos', s.preco_centavos)
                    order by s.ordem), '[]'::json)
                   from public.servicos s where s.ativo))
  from public.config c where c.id = 1;
$$;

-- Horários livres de um serviço em um dia. Todas as regras vivem aqui.
create or replace function public.horarios_livres(p_servico int, p_dia date)
returns table (hora text)
language plpgsql stable security definer set search_path = '' as $$
declare
  c public.config; s public.servicos; hoje date;
  m int; ini timestamptz; fim timestamptz; a_ini int; a_fim int;
begin
  select * into c from public.config where id = 1;
  select * into s from public.servicos where id = p_servico and ativo;
  if not found then return; end if;

  hoje := (now() at time zone c.fuso)::date;
  if p_dia is null or p_dia < hoje or p_dia > hoje + c.dias_a_frente then return; end if;
  if not (extract(dow from p_dia)::int = any (c.dias_semana)) then return; end if;

  a_ini := public.min_do_dia(c.almoco_ini);
  a_fim := public.min_do_dia(c.almoco_fim);

  for m in select g from generate_series(public.min_do_dia(c.abre),
                                         public.min_do_dia(c.fecha) - s.duracao_min,
                                         c.passo_min) g loop
    if a_ini is not null and m < a_fim and m + s.duracao_min > a_ini then continue; end if;
    ini := (p_dia::timestamp + make_interval(mins => m)) at time zone c.fuso;
    fim := ini + make_interval(mins => s.duracao_min);
    if ini < now() + make_interval(mins => c.antecedencia_min) then continue; end if;
    if public.periodo_ocupado(ini, fim) then continue; end if;
    hora := lpad((m / 60)::text, 2, '0') || ':' || lpad((m % 60)::text, 2, '0');
    return next;
  end loop;
end $$;

-- Cria o agendamento do cliente. Revalida tudo no servidor.
create or replace function public.criar_agendamento(
  p_servico int, p_dia date, p_hora text, p_nome text, p_tel text)
returns json
language plpgsql volatile security definer set search_path = '' as $$
declare
  c public.config; s public.servicos; v_tel text; v_nome text; v_ini timestamptz; v_ip text;
  novo public.agendamentos;
begin
  select * into c from public.config where id = 1;

  if char_length(coalesce(p_nome, '')) > 200 then raise exception 'NOME_INVALIDO'; end if;
  -- remove caracteres de controle e invisíveis (usados para disfarçar nomes)
  v_nome := regexp_replace(coalesce(p_nome, ''), '[\u0000-\u001F\u007F-\u009F\u00AD\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]', '', 'g');
  v_nome := btrim(regexp_replace(v_nome, '\s+', ' ', 'g'));
  if char_length(v_nome) < 2 or char_length(v_nome) > 60 then raise exception 'NOME_INVALIDO'; end if;

  v_tel := public.normalizar_tel(p_tel);
  if v_tel !~ '^55[1-9][0-9][0-9]{8,9}$' then raise exception 'TELEFONE_INVALIDO'; end if;

  select * into s from public.servicos where id = p_servico and ativo;
  if not found then raise exception 'SERVICO_INVALIDO'; end if;

  if p_hora is null or not exists (
       select 1 from public.horarios_livres(p_servico, p_dia) h where h.hora = p_hora) then
    raise exception 'HORARIO_INDISPONIVEL';
  end if;

  -- Proteção contra trotes e robôs
  if (select count(*) from public.agendamentos a
       where a.cliente_tel = v_tel and a.status in ('marcado', 'confirmado')
         and a.inicio > now()) >= c.max_agendamentos_por_tel then
    raise exception 'LIMITE_POR_TELEFONE';
  end if;
  -- Limite por conexão (endereço de internet), guardado só como código embaralhado
  v_ip := nullif(coalesce(
            current_setting('request.headers', true)::json->>'cf-connecting-ip',
            split_part(current_setting('request.headers', true)::json->>'x-forwarded-for', ',', 1)), '');
  if v_ip is not null then
    v_ip := encode(sha256(convert_to(btrim(v_ip) || ':barbearia', 'UTF8')), 'hex');
    if (select count(*) from public.tentativas_agendamento t
         where t.ip_hash = v_ip and t.criado_em > now() - interval '1 hour') >= 4
       or (select count(*) from public.tentativas_agendamento t
         where t.ip_hash = v_ip and t.criado_em > now() - interval '1 day') >= 10 then
      raise exception 'MUITAS_TENTATIVAS';
    end if;
  end if;
  -- Trava geral de segurança (ataque vindo de muitos endereços)
  if (select count(*) from public.agendamentos a
       where a.origem = 'site' and a.criado_em > now() - interval '1 hour') >= 60 then
    raise exception 'MUITAS_TENTATIVAS';
  end if;

  v_ini := (p_dia::timestamp + p_hora::time) at time zone c.fuso;
  if v_ip is not null then
    insert into public.tentativas_agendamento (ip_hash) values (v_ip);
    delete from public.tentativas_agendamento where criado_em < now() - interval '2 days';
  end if;
  begin
    insert into public.agendamentos (servico_id, cliente_nome, cliente_tel, inicio, origem)
    values (s.id, v_nome, v_tel, v_ini, 'site')
    returning * into novo;
  exception when exclusion_violation then
    raise exception 'HORARIO_INDISPONIVEL';
  end;

  return json_build_object('token', novo.token, 'inicio', novo.inicio, 'fim', novo.fim,
                           'servico', s.nome, 'preco_centavos', s.preco_centavos);
end $$;

-- O cliente vê o próprio agendamento pelo link secreto (token).
create or replace function public.ver_agendamento(p_token uuid) returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'servico', s.nome, 'preco_centavos', s.preco_centavos,
    'inicio', a.inicio, 'fim', a.fim, 'status', a.status,
    'nome', split_part(a.cliente_nome, ' ', 1),
    'barbearia', c.nome, 'endereco', c.endereco,
    'pode_cancelar', a.status in ('marcado', 'confirmado')
                     and a.inicio - make_interval(hours => c.cancelamento_limite_horas) > now(),
    'limite_horas', c.cancelamento_limite_horas)
  from public.agendamentos a
  join public.servicos s on s.id = a.servico_id
  cross join public.config c
  where a.token = p_token and c.id = 1;
$$;

-- O cliente cancela pelo link secreto, respeitando a antecedência mínima.
create or replace function public.cancelar_agendamento(p_token uuid) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare c public.config; v_id uuid;
begin
  select * into c from public.config where id = 1;
  update public.agendamentos a
     set status = 'cancelado', cancelado_por = 'cliente'
   where a.token = p_token
     and a.status in ('marcado', 'confirmado')
     and a.inicio - make_interval(hours => c.cancelamento_limite_horas) > now()
  returning a.id into v_id;
  if v_id is null then raise exception 'NAO_PODE_CANCELAR'; end if;
  return json_build_object('ok', true);
end $$;

-- =====================================================================
-- GATILHOS
-- =====================================================================

-- Calcula o fim pelo serviço e impede agendar sobre um bloqueio.
create or replace function public.tg_agendamento_antes() returns trigger
language plpgsql security definer set search_path = '' as $$
declare dur int; recalcular boolean;
begin
  if tg_op = 'INSERT' then
    recalcular := true;
  else
    recalcular := new.servico_id is distinct from old.servico_id
               or new.inicio is distinct from old.inicio;
  end if;

  new.cliente_tel := public.normalizar_tel(new.cliente_tel);

  if recalcular then
    select duracao_min into dur from public.servicos where id = new.servico_id;
    new.fim := new.inicio + make_interval(mins => dur);
    if exists (select 1 from public.bloqueios b
                where tstzrange(b.inicio, b.fim, '[)') && tstzrange(new.inicio, new.fim, '[)')) then
      raise exception 'HORARIO_BLOQUEADO';
    end if;
  end if;
  return new;
end $$;
create trigger agendamento_antes before insert or update on public.agendamentos
  for each row execute function public.tg_agendamento_antes();

-- Impede bloquear um período que já tem atendimento.
create or replace function public.tg_bloqueio_antes() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.agendamentos a
              where a.status <> 'cancelado'
                and tstzrange(a.inicio, a.fim, '[)') && tstzrange(new.inicio, new.fim, '[)')) then
    raise exception 'CONFLITO_COM_AGENDAMENTO';
  end if;
  return new;
end $$;
create trigger bloqueio_antes before insert or update on public.bloqueios
  for each row execute function public.tg_bloqueio_antes();

-- Coloca as mensagens de WhatsApp na fila.
create or replace function public.tg_agendamento_mensagens() returns trigger
language plpgsql security definer set search_path = '' as $$
declare c public.config;
begin
  select * into c from public.config where id = 1;

  if tg_op = 'INSERT' then
    if new.status in ('marcado', 'confirmado') then
      if new.aceita_whatsapp then
        insert into public.mensagens (agendamento_id, tipo, destino)
        values (new.id, 'confirmacao', new.cliente_tel);
        if new.inicio - make_interval(hours => c.lembrete_horas) > now() + interval '10 minutes' then
          insert into public.mensagens (agendamento_id, tipo, destino, enviar_em)
          values (new.id, 'lembrete', new.cliente_tel,
                  new.inicio - make_interval(hours => c.lembrete_horas));
        end if;
      end if;
      if new.origem = 'site' then
        insert into public.mensagens (agendamento_id, tipo, destino)
        values (new.id, 'aviso_barbeiro', c.whatsapp_barbeiro);
      end if;
    end if;

  elsif tg_op = 'UPDATE' then
    if new.status = 'cancelado' and old.status <> 'cancelado' then
      update public.mensagens set status = 'cancelada'
       where agendamento_id = new.id and status = 'pendente';
      if new.cancelado_por = 'cliente' then
        insert into public.mensagens (agendamento_id, tipo, destino)
        values (new.id, 'cancelamento', c.whatsapp_barbeiro);
      end if;
    elsif new.inicio is distinct from old.inicio then
      update public.mensagens
         set enviar_em = new.inicio - make_interval(hours => c.lembrete_horas)
       where agendamento_id = new.id and tipo = 'lembrete' and status = 'pendente';
    end if;
  end if;
  return null;
end $$;
create trigger agendamento_mensagens after insert or update on public.agendamentos
  for each row execute function public.tg_agendamento_mensagens();

-- =====================================================================
-- FILA: usada só pelo robô de envio (Edge Function), nunca pelo site
-- =====================================================================
create or replace function public.pegar_mensagens(p_limite int default 20)
returns table (id bigint, tipo public.tipo_msg, destino text, tentativas int,
               cliente_nome text, servico text, preco_centavos int, inicio timestamptz,
               token uuid, cliente_tel text, fuso text, barbearia text, endereco text)
language plpgsql volatile security definer set search_path = '' as $$
#variable_conflict use_column
begin
  -- Mensagens que perderam o sentido não são enviadas
  update public.mensagens m set status = 'cancelada', erro = 'expirada'
   where m.status = 'pendente'
     and ((m.tipo in ('confirmacao', 'aviso_barbeiro', 'cancelamento')
           and m.enviar_em < now() - interval '2 hours')
       or (m.tipo = 'lembrete' and exists (
             select 1 from public.agendamentos a
              where a.id = m.agendamento_id and a.inicio < now())));

  -- Devolve à fila as que travaram no meio de um envio
  update public.mensagens m set status = 'pendente'
   where m.status = 'enviando' and m.travada_em < now() - interval '10 minutes';

  return query
  with alvo as (
    select m.id as mid from public.mensagens m
     where m.status = 'pendente' and m.enviar_em <= now() and m.tentativas < 5
     order by m.enviar_em
     limit p_limite
     for update skip locked
  ), upd as (
    update public.mensagens m
       set status = 'enviando', travada_em = now(), tentativas = m.tentativas + 1
      from alvo where m.id = alvo.mid
    returning m.id, m.tipo, m.destino, m.tentativas, m.agendamento_id
  )
  select u.id, u.tipo, u.destino, u.tentativas,
         a.cliente_nome, s.nome, s.preco_centavos, a.inicio, a.token, a.cliente_tel,
         c.fuso, c.nome, c.endereco
    from upd u
    join public.agendamentos a on a.id = u.agendamento_id
    join public.servicos s on s.id = a.servico_id
   cross join public.config c
   where c.id = 1;
end $$;

-- =====================================================================
-- REGRAS DE ACESSO (RLS)
-- =====================================================================
alter table public.config       enable row level security;
alter table public.servicos     enable row level security;
alter table public.admins       enable row level security;
alter table public.agendamentos enable row level security;
alter table public.bloqueios    enable row level security;
alter table public.mensagens    enable row level security;
alter table public.tentativas_agendamento enable row level security; -- sem regras: ninguém lê pelo site

create policy "admin gerencia config"       on public.config       for all    to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin gerencia servicos"     on public.servicos     for all    to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin gerencia agendamentos" on public.agendamentos for all    to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin gerencia bloqueios"    on public.bloqueios    for all    to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin le mensagens"          on public.mensagens    for select to authenticated using (public.is_admin());
create policy "usuario ve a propria linha"  on public.admins       for select to authenticated using (user_id = (select auth.uid()));

-- =====================================================================
-- PERMISSÕES DAS FUNÇÕES
-- No Supabase toda função nova nasce executável pelo público; aqui
-- fechamos tudo e abrimos só o necessário.
-- =====================================================================
revoke execute on function public.is_admin()                               from public, anon;
revoke execute on function public.min_do_dia(time)                         from public, anon, authenticated;
revoke execute on function public.normalizar_tel(text)                     from public, anon, authenticated;
revoke execute on function public.periodo_ocupado(timestamptz, timestamptz) from public, anon, authenticated;
revoke execute on function public.pegar_mensagens(int)                     from public, anon, authenticated;
revoke execute on function public.info_publica()                           from public;
revoke execute on function public.horarios_livres(int, date)               from public;
revoke execute on function public.criar_agendamento(int, date, text, text, text) from public;
revoke execute on function public.ver_agendamento(uuid)                    from public;
revoke execute on function public.cancelar_agendamento(uuid)               from public;

grant execute on function public.is_admin()                               to authenticated;
grant execute on function public.info_publica()                           to anon, authenticated;
grant execute on function public.horarios_livres(int, date)               to anon, authenticated;
grant execute on function public.criar_agendamento(int, date, text, text, text) to anon, authenticated;
grant execute on function public.ver_agendamento(uuid)                    to anon, authenticated;
grant execute on function public.cancelar_agendamento(uuid)               to anon, authenticated;
grant execute on function public.pegar_mensagens(int)                     to service_role;

-- =====================================================================
-- TEMPO REAL: a agenda do barbeiro atualiza sozinha a cada agendamento
-- =====================================================================
alter publication supabase_realtime add table public.agendamentos;
