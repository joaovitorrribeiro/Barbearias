-- =====================================================================
-- BARBEARIA · MELHORIAS (rodar DEPOIS de schema.sql e gestao.sql)
-- Pode ser rodado em um banco que já está em uso: não apaga agendamentos.
--
-- Acrescenta:
--  1. Equipe: mais de um profissional, cada um com a própria agenda
--  2. Página da barbearia: Instagram, mapa, avaliação, pagamento, "sobre"
--  3. Próximos horários livres logo depois de escolher o serviço
--  4. Remarcar de verdade pelo link do cliente
--  5. Fila de espera: quem não achou horário é avisado quando abrir vaga
--  6. Convite de retorno (com consentimento do cliente)
--  7. Pedido de avaliação no Google depois do atendimento
--  8. Cartão fidelidade (a cada N atendimentos, um prêmio)
--  9. Painel de resultados do app e números por profissional
-- 10. Confirmação do WhatsApp por código (opcional; desligada por padrão)
-- =====================================================================

create extension if not exists btree_gist with schema extensions;
set search_path = public, extensions;

-- =====================================================================
-- 1. EQUIPE
-- =====================================================================
create table if not exists public.profissionais (
  id          serial primary key,
  nome        text not null check (char_length(nome) between 2 and 40),
  whatsapp    text check (whatsapp is null or whatsapp ~ '^55[1-9][0-9][0-9]{8,9}$'),
  dias_semana int[],          -- vazio = segue os dias da barbearia
  ativo       boolean not null default true,
  ordem       int not null default 0
);
insert into public.profissionais (nome, ordem)
select 'Barbeiro', 1 where not exists (select 1 from public.profissionais);

alter table public.agendamentos
  add column if not exists profissional_id  int references public.profissionais,
  add column if not exists remarcacoes      int not null default 0,
  add column if not exists aceita_retorno   boolean not null default false,
  add column if not exists premio_usado     boolean not null default false,
  add column if not exists via_lista_espera boolean not null default false;
update public.agendamentos
   set profissional_id = (select id from public.profissionais order by ordem, id limit 1)
 where profissional_id is null;
alter table public.agendamentos alter column profissional_id set not null;
create index if not exists agendamentos_prof_idx on public.agendamentos (profissional_id, inicio);

-- A trava contra horário duplicado passa a ser por profissional
alter table public.agendamentos drop constraint if exists sem_sobreposicao;
alter table public.agendamentos add constraint sem_sobreposicao
  exclude using gist (profissional_id with =, tstzrange(inicio, fim, '[)') with &&)
  where (status <> 'cancelado');

-- Bloqueio sem profissional = vale para a barbearia toda
alter table public.bloqueios add column if not exists profissional_id int references public.profissionais on delete cascade;

-- =====================================================================
-- 2. PÁGINA DA BARBEARIA E NOVAS REGRAS
-- =====================================================================
alter table public.config
  add column if not exists complemento        text not null default '',
  add column if not exists instagram          text not null default '' check (instagram ~ '^[A-Za-z0-9._]{0,30}$'),
  add column if not exists link_mapa          text not null default '' check (link_mapa = '' or link_mapa ~ '^https://'),
  add column if not exists link_avaliacao     text not null default '' check (link_avaliacao = '' or link_avaliacao ~ '^https://'),
  add column if not exists sobre              text not null default '' check (char_length(sobre) <= 200),
  add column if not exists formas_pagamento   text[] not null default '{pix,dinheiro,cartao}',
  add column if not exists retorno_dias       int not null default 0 check (retorno_dias = 0 or retorno_dias between 7 and 120),
  add column if not exists pedir_avaliacao    boolean not null default true,
  add column if not exists fidelidade_meta    int not null default 0 check (fidelidade_meta = 0 or fidelidade_meta between 3 and 30),
  add column if not exists fidelidade_premio  text not null default 'um corte grátis' check (char_length(fidelidade_premio) between 2 and 60),
  add column if not exists max_remarcacoes    int not null default 2 check (max_remarcacoes between 0 and 5);

-- =====================================================================
-- 3. FILA DE ESPERA
-- =====================================================================
create table if not exists public.lista_espera (
  id              uuid primary key default gen_random_uuid(),
  servico_id      int not null references public.servicos,
  profissional_id int references public.profissionais on delete set null,  -- vazio = qualquer um
  dia             date not null,
  cliente_nome    text not null check (char_length(cliente_nome) between 2 and 60),
  cliente_tel     text check (cliente_tel is null or cliente_tel ~ '^55[1-9][0-9][0-9]{8,9}$'),
  status          text not null default 'aguardando' check (status in ('aguardando', 'avisado', 'agendou', 'saiu')),
  avisado_em      timestamptz,
  criado_em       timestamptz not null default now()
);
create index if not exists lista_espera_dia_idx on public.lista_espera (dia, status);
create index if not exists lista_espera_tel_idx on public.lista_espera (cliente_tel);

-- =====================================================================
-- 4. MENSAGENS: tipo vira texto (aceita os novos tipos sem travar o banco)
-- =====================================================================
drop function if exists public.pegar_mensagens(int);
alter table public.mensagens alter column tipo type text using tipo::text;
drop type if exists public.tipo_msg;
alter table public.mensagens drop constraint if exists mensagens_tipo_check;
alter table public.mensagens add constraint mensagens_tipo_check check (tipo in
  ('confirmacao', 'aviso_barbeiro', 'lembrete', 'cancelamento', 'remarcado', 'retorno', 'avaliacao', 'vaga_aberta'));
alter table public.mensagens alter column agendamento_id drop not null;
alter table public.mensagens add column if not exists lista_espera_id uuid references public.lista_espera on delete cascade;
alter table public.mensagens drop constraint if exists mensagens_origem_check;
alter table public.mensagens add constraint mensagens_origem_check check (agendamento_id is not null or lista_espera_id is not null);
create index if not exists mensagens_destino_idx on public.mensagens (destino, tipo);

-- =====================================================================
-- 5. CONFIRMAÇÃO DO WHATSAPP POR CÓDIGO (opcional, desligada por padrão)
-- Ligada: na primeira vez em cada celular, o cliente recebe um código no
-- WhatsApp. O celular fica lembrado por 90 dias ("chave do aparelho").
-- O código e a chave são guardados só como resumo (hash), nunca em texto.
-- =====================================================================
alter table public.config add column if not exists confirmar_por_codigo boolean not null default false;
-- Ligada (no ar, com o Turnstile configurado): agendar e entrar na fila só pela função
-- /api/agendar do Cloudflare Pages, que confere o anti-robô e informa o IP real.
alter table public.config add column if not exists exigir_verificacao boolean not null default false;

create table if not exists public.codigos_verificacao (
  id          uuid primary key default gen_random_uuid(),
  tel         text not null,
  codigo_hash text not null,
  ip_hash     text,
  tentativas  int not null default 0,
  usado       boolean not null default false,
  expira_em   timestamptz not null,
  criado_em   timestamptz not null default now()
);
create index if not exists codigos_tel_idx on public.codigos_verificacao (tel, criado_em);
create index if not exists codigos_ip_idx  on public.codigos_verificacao (ip_hash, criado_em);

create table if not exists public.aparelhos (
  chave_hash text primary key,
  tel        text not null,
  expira_em  timestamptz not null,
  ultimo_uso timestamptz not null default now(),
  criado_em  timestamptz not null default now()
);
create index if not exists aparelhos_tel_idx on public.aparelhos (tel);

-- =====================================================================
-- 6. DATAS ESPECIAIS: abre a agenda numa data avulsa (um domingo, uma
-- segunda antes do Natal) ou muda o horário só daquele dia.
-- Vale para toda a equipe. Nesse dia não há pausa de almoço automática
-- (se precisar, bloqueie o horário na agenda).
-- =====================================================================
create table if not exists public.datas_especiais (
  dia        date primary key,
  abre       time not null,
  fecha      time not null,
  observacao text check (observacao is null or char_length(observacao) <= 60),
  criado_em  timestamptz not null default now(),
  constraint datas_especiais_horario check (fecha > abre)
);

-- =====================================================================
-- FUNÇÕES AUXILIARES (internas)
-- =====================================================================
create or replace function public.prof_trabalha(p_prof int, p_dia date) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.profissionais p cross join public.config c
     where p.id = p_prof and p.ativo and c.id = 1
       and (extract(dow from p_dia)::int = any (coalesce(nullif(p.dias_semana, '{}'), c.dias_semana))
            or exists (select 1 from public.datas_especiais e where e.dia = p_dia)));
$$;

-- Período ocupado para um profissional (bloqueio geral também conta).
-- p_ignorar: o próprio agendamento, ao remarcar para um horário que encosta no atual.
drop function if exists public.periodo_ocupado(timestamptz, timestamptz);
create or replace function public.periodo_ocupado(p_ini timestamptz, p_fim timestamptz, p_prof int, p_ignorar uuid default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.agendamentos a
                  where a.status <> 'cancelado' and a.profissional_id = p_prof
                    and a.id is distinct from p_ignorar
                    and tstzrange(a.inicio, a.fim, '[)') && tstzrange(p_ini, p_fim, '[)'))
      or exists (select 1 from public.bloqueios b
                  where (b.profissional_id is null or b.profissional_id = p_prof)
                    and tstzrange(b.inicio, b.fim, '[)') && tstzrange(p_ini, p_fim, '[)'));
$$;

-- Horários livres de um profissional (interno; o público usa horarios_livres)
create or replace function public.horarios_prof(p_servico int, p_dia date, p_prof int, p_ignorar uuid default null)
returns table (hora text)
language plpgsql stable security definer set search_path = '' as $$
declare
  c public.config; s public.servicos; e public.datas_especiais; hoje date;
  m int; ini timestamptz; fim timestamptz; a_ini int; a_fim int; v_abre time; v_fecha time;
begin
  select * into c from public.config where id = 1;
  select * into s from public.servicos where id = p_servico and ativo;
  if not found then return; end if;
  hoje := (now() at time zone c.fuso)::date;
  if p_dia is null or p_dia < hoje or p_dia > hoje + c.dias_a_frente then return; end if;
  if not public.prof_trabalha(p_prof, p_dia) then return; end if;
  -- Data especial: usa o horário dela, sem pausa de almoço
  select * into e from public.datas_especiais where dia = p_dia;
  if found then
    v_abre := e.abre; v_fecha := e.fecha;
  else
    v_abre := c.abre; v_fecha := c.fecha;
    a_ini := public.min_do_dia(c.almoco_ini);
    a_fim := public.min_do_dia(c.almoco_fim);
  end if;
  for m in select g from generate_series(public.min_do_dia(v_abre),
                                         public.min_do_dia(v_fecha) - s.duracao_min, c.passo_min) g loop
    if a_ini is not null and m < a_fim and m + s.duracao_min > a_ini then continue; end if;
    ini := (p_dia::timestamp + make_interval(mins => m)) at time zone c.fuso;
    fim := ini + make_interval(mins => s.duracao_min);
    if ini < now() + make_interval(mins => c.antecedencia_min) then continue; end if;
    if public.periodo_ocupado(ini, fim, p_prof, p_ignorar) then continue; end if;
    hora := lpad((m / 60)::text, 2, '0') || ':' || lpad((m % 60)::text, 2, '0');
    return next;
  end loop;
end $$;

-- Escolhe quem atende quando o cliente marca "qualquer profissional":
-- entre os livres naquele horário, o que tem menos atendimentos no dia.
create or replace function public.escolher_prof(p_servico int, p_dia date, p_hora text, p_ignorar uuid default null)
returns int language sql stable security definer set search_path = '' as $$
  select p.id from public.profissionais p
   where p.ativo and exists (select 1 from public.horarios_prof(p_servico, p_dia, p.id, p_ignorar) h where h.hora = p_hora)
   order by (select count(*) from public.agendamentos a cross join public.config c
              where c.id = 1 and a.profissional_id = p.id and a.status <> 'cancelado'
                and (a.inicio at time zone c.fuso)::date = p_dia), p.ordem, p.id
   limit 1;
$$;

-- Hora "decente" para mensagens que não têm hora certa (entre 9h e 20h)
create or replace function public.hora_comercial(p_quando timestamptz) returns timestamptz
language plpgsql stable security definer set search_path = '' as $$
declare c public.config; l timestamp;
begin
  select * into c from public.config where id = 1;
  l := p_quando at time zone c.fuso;
  if l::time < time '09:00' then return (l::date + time '10:00') at time zone c.fuso; end if;
  if l::time > time '20:00' then return (l::date + 1 + time '10:00') at time zone c.fuso; end if;
  return p_quando;
end $$;

-- Selos do cartão fidelidade de um telefone
create or replace function public.fidelidade_de(p_tel text) returns json
language sql stable security definer set search_path = '' as $$
  with c as (select fidelidade_meta as meta, fidelidade_premio as premio from public.config where id = 1),
       ultimo as (select max(inicio) as quando from public.agendamentos
                   where cliente_tel = p_tel and status = 'concluido' and premio_usado)
  select json_build_object(
    'meta', c.meta, 'premio', c.premio,
    'selos', (select count(*) from public.agendamentos a, ultimo u
               where a.cliente_tel = p_tel and a.status = 'concluido' and not a.premio_usado
                 and (u.quando is null or a.inicio > u.quando)))
  from c;
$$;

-- Fila única para mexer na agenda. Pedidos que chegam no mesmo instante passam
-- um de cada vez (milissegundos), e cada um enxerga o que o anterior gravou.
-- Sem isso, testes com pedidos simultâneos mostraram: um telefone com limite 2
-- conseguiu 5 horários; um bloqueio e um agendamento entraram no mesmo período;
-- e, com equipe, o 2º cliente de "qualquer um" era recusado com outro profissional livre.
create or replace function public.travar_agenda() returns void
language sql volatile set search_path = '' as $$
  select pg_advisory_xact_lock(hashtext('barbearia:agenda'));
$$;
revoke execute on function public.travar_agenda() from public, anon, authenticated;

-- Endereço de internet de quem está agendando.
-- 1º: o IP informado pelo servidor do site (Cloudflare Pages, depois de conferir o Turnstile).
--     Só as funções *_verificado, que o público não pode chamar, gravam esse valor.
-- 2º: cabeçalhos repassados pelo Supabase (cf-connecting-ip; x-forwarded-for pode ser forjado).
create or replace function public.ip_do_cliente() returns text
language sql stable set search_path = '' as $$
  select nullif(btrim(coalesce(
    nullif(current_setting('barbearia.ip_verificado', true), ''),
    current_setting('request.headers', true)::json->>'cf-connecting-ip',
    split_part(current_setting('request.headers', true)::json->>'x-forwarded-for', ',', 1))), '');
$$;
revoke execute on function public.ip_do_cliente() from public, anon, authenticated;

-- Com "exigir_verificacao" ligada, recusa o que não passou pelo anti-robô
create or replace function public.exigir_verificado() returns void
language plpgsql stable set search_path = '' as $$
begin
  if (select exigir_verificacao from public.config where id = 1)
     and nullif(current_setting('barbearia.ip_verificado', true), '') is null then
    raise exception 'VERIFICACAO_NECESSARIA';
  end if;
end $$;
revoke execute on function public.exigir_verificado() from public, anon, authenticated;

-- Com a confirmação ligada, o agendamento exige a chave do aparelho daquele telefone
create or replace function public.conferir_chave(p_tel text, p_chave uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  if not (select confirmar_por_codigo from public.config where id = 1) then return; end if;
  if p_chave is null then raise exception 'CODIGO_NECESSARIO'; end if;
  update public.aparelhos set ultimo_uso = now()
   where chave_hash = encode(sha256(convert_to(p_chave::text, 'UTF8')), 'hex')
     and tel = p_tel and expira_em > now();
  if not found then raise exception 'CODIGO_NECESSARIO'; end if;
end $$;
revoke execute on function public.conferir_chave(text, uuid) from public, anon, authenticated;

revoke execute on function public.prof_trabalha(int, date)                          from public, anon, authenticated;
revoke execute on function public.periodo_ocupado(timestamptz, timestamptz, int, uuid) from public, anon, authenticated;
revoke execute on function public.horarios_prof(int, date, int, uuid)               from public, anon, authenticated;
revoke execute on function public.escolher_prof(int, date, text, uuid)              from public, anon, authenticated;
revoke execute on function public.hora_comercial(timestamptz)                       from public, anon, authenticated;
revoke execute on function public.fidelidade_de(text)                               from public, anon, authenticated;

-- =====================================================================
-- FUNÇÕES PÚBLICAS
-- =====================================================================
create or replace function public.info_publica() returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'nome', c.nome, 'complemento', c.complemento, 'endereco', c.endereco,
    'whatsapp', c.whatsapp_barbeiro, 'instagram', c.instagram,
    'link_mapa', c.link_mapa, 'link_avaliacao', c.link_avaliacao, 'sobre', c.sobre,
    'formas_pagamento', c.formas_pagamento,
    'abre', to_char(c.abre, 'HH24:MI'), 'fecha', to_char(c.fecha, 'HH24:MI'),
    'almoco_ini', to_char(c.almoco_ini, 'HH24:MI'), 'almoco_fim', to_char(c.almoco_fim, 'HH24:MI'),
    'dias_semana', (select coalesce(array_agg(distinct d order by d), c.dias_semana)
                      from public.profissionais p,
                           unnest(coalesce(nullif(p.dias_semana, '{}'), c.dias_semana)) d
                     where p.ativo),
    'dias_a_frente', c.dias_a_frente,
    'hoje', (now() at time zone c.fuso)::date,
    'datas_especiais', (select coalesce(json_agg(json_build_object('dia', e.dia,
                           'abre', to_char(e.abre, 'HH24:MI'), 'fecha', to_char(e.fecha, 'HH24:MI'),
                           'observacao', e.observacao) order by e.dia), '[]'::json)
                          from public.datas_especiais e
                         where e.dia between (now() at time zone c.fuso)::date
                                         and (now() at time zone c.fuso)::date + c.dias_a_frente),
    'cancelamento_limite_horas', c.cancelamento_limite_horas,
    'confirmar_por_codigo', c.confirmar_por_codigo,
    'retorno', c.retorno_dias > 0,
    'fidelidade', case when c.fidelidade_meta > 0
                       then json_build_object('meta', c.fidelidade_meta, 'premio', c.fidelidade_premio) end,
    'profissionais', (select coalesce(json_agg(json_build_object('id', p.id, 'nome', p.nome,
                          'dias_semana', coalesce(nullif(p.dias_semana, '{}'), c.dias_semana)) order by p.ordem, p.id), '[]'::json)
                        from public.profissionais p where p.ativo),
    'servicos', (select coalesce(json_agg(json_build_object(
                    'id', s.id, 'nome', s.nome,
                    'duracao_min', s.duracao_min, 'preco_centavos', s.preco_centavos)
                    order by s.ordem), '[]'::json)
                   from public.servicos s where s.ativo))
  from public.config c where c.id = 1;
$$;

-- Horários livres: de um profissional, ou de qualquer um (p_profissional vazio)
drop function if exists public.horarios_livres(int, date);
create or replace function public.horarios_livres(p_servico int, p_dia date, p_profissional int default null)
returns table (hora text)
language sql stable security definer set search_path = '' as $$
  select distinct h.hora
    from public.profissionais p
   cross join lateral public.horarios_prof(p_servico, p_dia, p.id) h
   where p.ativo and (p_profissional is null or p.id = p_profissional)
   order by h.hora;
$$;

-- Próximos horários livres (até 2 por dia, para dar opção de dias diferentes)
create or replace function public.proximos_horarios(p_servico int, p_profissional int default null, p_limite int default 6)
returns table (dia date, hora text)
language plpgsql stable security definer set search_path = '' as $$
declare c public.config; d date; n int := 0; h record; por_dia int;
begin
  select * into c from public.config where id = 1;
  p_limite := least(greatest(coalesce(p_limite, 6), 1), 12);
  for d in select g::date from generate_series((now() at time zone c.fuso)::date,
                                               (now() at time zone c.fuso)::date + c.dias_a_frente, interval '1 day') g loop
    por_dia := 0;
    for h in select x.hora from public.horarios_livres(p_servico, d, p_profissional) x loop
      dia := d; hora := h.hora; return next;
      n := n + 1; por_dia := por_dia + 1;
      exit when por_dia >= 2 or n >= p_limite;
    end loop;
    exit when n >= p_limite;
  end loop;
end $$;

-- Cria o agendamento do cliente. Revalida tudo no servidor.
drop function if exists public.criar_agendamento(int, date, text, text, text);
drop function if exists public.criar_agendamento(int, date, text, text, text, int, boolean);
create or replace function public.criar_agendamento(
  p_servico int, p_dia date, p_hora text, p_nome text, p_tel text,
  p_profissional int default null, p_aceita_retorno boolean default false, p_chave uuid default null)
returns json
language plpgsql volatile security definer set search_path = '' as $$
declare
  c public.config; s public.servicos; v_tel text; v_nome text; v_ini timestamptz; v_ip text;
  v_prof int; v_prof_nome text; v_fila boolean; novo public.agendamentos;
begin
  perform public.travar_agenda();
  select * into c from public.config where id = 1;

  if char_length(coalesce(p_nome, '')) > 200 then raise exception 'NOME_INVALIDO'; end if;
  v_nome := regexp_replace(coalesce(p_nome, ''), '[\u0000-\u001F\u007F-\u009F\u00AD\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]', '', 'g');
  v_nome := btrim(regexp_replace(v_nome, '\s+', ' ', 'g'));
  if char_length(v_nome) < 2 or char_length(v_nome) > 60 then raise exception 'NOME_INVALIDO'; end if;

  v_tel := public.normalizar_tel(p_tel);
  if v_tel !~ '^55[1-9][0-9][0-9]{8,9}$' then raise exception 'TELEFONE_INVALIDO'; end if;
  perform public.exigir_verificado();
  perform public.conferir_chave(v_tel, p_chave);

  select * into s from public.servicos where id = p_servico and ativo;
  if not found then raise exception 'SERVICO_INVALIDO'; end if;

  if p_profissional is not null then
    if p_hora is null or not exists (select 1 from public.horarios_prof(p_servico, p_dia, p_profissional) h where h.hora = p_hora) then
      raise exception 'HORARIO_INDISPONIVEL';
    end if;
    v_prof := p_profissional;
  else
    v_prof := public.escolher_prof(p_servico, p_dia, p_hora);
    if v_prof is null then raise exception 'HORARIO_INDISPONIVEL'; end if;
  end if;

  if (select count(*) from public.agendamentos a
       where a.cliente_tel = v_tel and a.status in ('marcado', 'confirmado')
         and a.inicio > now()) >= c.max_agendamentos_por_tel then
    raise exception 'LIMITE_POR_TELEFONE';
  end if;
  v_ip := public.ip_do_cliente();
  if v_ip is not null then
    v_ip := encode(sha256(convert_to(btrim(v_ip) || ':barbearia', 'UTF8')), 'hex');
    -- Folga para operadoras de celular, que colocam muitos clientes no mesmo endereço (CGNAT)
    if (select count(*) from public.tentativas_agendamento t
         where t.ip_hash = v_ip and t.criado_em > now() - interval '1 hour') >= 8
       or (select count(*) from public.tentativas_agendamento t
         where t.ip_hash = v_ip and t.criado_em > now() - interval '1 day') >= 20 then
      raise exception 'MUITAS_TENTATIVAS';
    end if;
  end if;
  if (select count(*) from public.agendamentos a
       where a.origem = 'site' and a.criado_em > now() - interval '1 hour') >= 60 then
    raise exception 'MUITAS_TENTATIVAS';
  end if;

  v_ini := (p_dia::timestamp + p_hora::time) at time zone c.fuso;
  if v_ip is not null then
    insert into public.tentativas_agendamento (ip_hash) values (v_ip);
    delete from public.tentativas_agendamento where criado_em < now() - interval '2 days';
  end if;

  -- Veio da fila de espera? (foi avisado de vaga nesse dia)
  update public.lista_espera set status = 'agendou'
   where cliente_tel = v_tel and dia = p_dia and status in ('aguardando', 'avisado');
  v_fila := found and exists (select 1 from public.lista_espera
                               where cliente_tel = v_tel and dia = p_dia and avisado_em is not null);

  begin
    insert into public.agendamentos (servico_id, profissional_id, cliente_nome, cliente_tel, inicio, origem,
                                     aceita_retorno, via_lista_espera)
    values (s.id, v_prof, v_nome, v_tel, v_ini, 'site', coalesce(p_aceita_retorno, false), coalesce(v_fila, false))
    returning * into novo;
  exception when exclusion_violation then
    raise exception 'HORARIO_INDISPONIVEL';
  end;

  select nome into v_prof_nome from public.profissionais where id = v_prof;
  return json_build_object('token', novo.token, 'inicio', novo.inicio, 'fim', novo.fim,
                           'servico', s.nome, 'preco_centavos', novo.preco_centavos,
                           'profissional', v_prof_nome,
                           'mostrar_profissional', (select count(*) > 1 from public.profissionais where ativo));
end $$;

-- O cliente vê o próprio agendamento pelo link secreto
create or replace function public.ver_agendamento(p_token uuid) returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'servico', s.nome, 'servico_id', s.id, 'preco_centavos', a.preco_centavos,
    'inicio', a.inicio, 'fim', a.fim, 'status', a.status,
    'nome', split_part(a.cliente_nome, ' ', 1),
    'profissional', p.nome, 'profissional_id', p.id,
    'mostrar_profissional', (select count(*) > 1 from public.profissionais where ativo),
    'barbearia', c.nome, 'endereco', c.endereco,
    'pode_cancelar', a.status in ('marcado', 'confirmado')
                     and a.inicio - make_interval(hours => c.cancelamento_limite_horas) > now(),
    'pode_remarcar', a.status in ('marcado', 'confirmado')
                     and a.inicio - make_interval(hours => c.cancelamento_limite_horas) > now()
                     and a.remarcacoes < c.max_remarcacoes,
    'limite_horas', c.cancelamento_limite_horas,
    'fidelidade', case when c.fidelidade_meta > 0 and a.cliente_tel is not null
                       then public.fidelidade_de(a.cliente_tel) end)
  from public.agendamentos a
  join public.servicos s on s.id = a.servico_id
  join public.profissionais p on p.id = a.profissional_id
  cross join public.config c
  where a.token = p_token and c.id = 1;
$$;

-- Horários para remarcar (o horário atual do próprio cliente não atrapalha)
create or replace function public.horarios_para_remarcar(p_token uuid, p_dia date)
returns table (hora text)
language plpgsql stable security definer set search_path = '' as $$
declare a public.agendamentos;
begin
  select * into a from public.agendamentos where token = p_token and status in ('marcado', 'confirmado');
  if not found then return; end if;
  return query
    select distinct h.hora from public.profissionais p
     cross join lateral public.horarios_prof(a.servico_id, p_dia, p.id, a.id) h
     where p.id = a.profissional_id or
           -- se o profissional dele não trabalha mais, oferece qualquer um
           (not exists (select 1 from public.profissionais x where x.id = a.profissional_id and x.ativo) and p.ativo)
     order by 1;
end $$;

-- Remarca pelo link: mesmo serviço e mesmo profissional, outro dia ou hora
create or replace function public.remarcar_agendamento(p_token uuid, p_dia date, p_hora text) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare c public.config; a public.agendamentos; v_ini timestamptz; v_prof int;
begin
  perform public.travar_agenda();
  select * into c from public.config where id = 1;
  select * into a from public.agendamentos where token = p_token for update;
  if not found or a.status not in ('marcado', 'confirmado')
     or a.inicio - make_interval(hours => c.cancelamento_limite_horas) <= now() then
    raise exception 'NAO_PODE_REMARCAR';
  end if;
  if a.remarcacoes >= c.max_remarcacoes then raise exception 'LIMITE_REMARCACOES'; end if;
  if p_hora is null or not exists (select 1 from public.horarios_para_remarcar(p_token, p_dia) h where h.hora = p_hora) then
    raise exception 'HORARIO_INDISPONIVEL';
  end if;
  v_prof := a.profissional_id;
  if not exists (select 1 from public.profissionais where id = v_prof and ativo) then
    v_prof := public.escolher_prof(a.servico_id, p_dia, p_hora, a.id);
  end if;
  v_ini := (p_dia::timestamp + p_hora::time) at time zone c.fuso;
  begin
    update public.agendamentos
       set inicio = v_ini, profissional_id = v_prof, remarcacoes = remarcacoes + 1, status = 'marcado'
     where id = a.id returning * into a;
  exception when exclusion_violation then
    raise exception 'HORARIO_INDISPONIVEL';
  end;
  return json_build_object('ok', true, 'inicio', a.inicio, 'fim', a.fim);
end $$;

-- Entrar na fila de espera de um dia
drop function if exists public.entrar_lista_espera(int, date, text, text, int);
create or replace function public.entrar_lista_espera(
  p_servico int, p_dia date, p_nome text, p_tel text, p_profissional int default null, p_chave uuid default null) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare c public.config; v_tel text; v_nome text; hoje date; v_ip text;
begin
  perform public.travar_agenda();
  select * into c from public.config where id = 1;
  hoje := (now() at time zone c.fuso)::date;
  v_nome := btrim(regexp_replace(regexp_replace(coalesce(left(p_nome, 200), ''),
              '[\u0000-\u001F\u007F-\u009F\u00AD\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]', '', 'g'), '\s+', ' ', 'g'));
  if char_length(v_nome) < 2 or char_length(v_nome) > 60 then raise exception 'NOME_INVALIDO'; end if;
  v_tel := public.normalizar_tel(p_tel);
  if v_tel !~ '^55[1-9][0-9][0-9]{8,9}$' then raise exception 'TELEFONE_INVALIDO'; end if;
  perform public.exigir_verificado();
  perform public.conferir_chave(v_tel, p_chave);
  if not exists (select 1 from public.servicos where id = p_servico and ativo) then raise exception 'SERVICO_INVALIDO'; end if;
  if p_dia is null or p_dia < hoje or p_dia > hoje + c.dias_a_frente then raise exception 'DIA_INVALIDO'; end if;
  if p_profissional is not null and not exists (select 1 from public.profissionais where id = p_profissional and ativo) then
    raise exception 'DIA_INVALIDO';
  end if;
  if exists (select 1 from public.lista_espera where cliente_tel = v_tel and dia = p_dia and status in ('aguardando', 'avisado')) then
    return json_build_object('ok', true, 'ja_estava', true);
  end if;
  if (select count(*) from public.lista_espera where cliente_tel = v_tel and status in ('aguardando', 'avisado') and dia >= hoje) >= 3
     or (select count(*) from public.lista_espera where criado_em > now() - interval '1 hour') >= 40 then
    raise exception 'MUITAS_TENTATIVAS';
  end if;
  -- Mesmo limite por conexão do agendamento: impede encher a fila com números de terceiros
  v_ip := public.ip_do_cliente();
  if v_ip is not null then
    v_ip := encode(sha256(convert_to(btrim(v_ip) || ':barbearia', 'UTF8')), 'hex');
    if (select count(*) from public.tentativas_agendamento t
         where t.ip_hash = v_ip and t.criado_em > now() - interval '1 hour') >= 8
       or (select count(*) from public.tentativas_agendamento t
         where t.ip_hash = v_ip and t.criado_em > now() - interval '1 day') >= 20 then
      raise exception 'MUITAS_TENTATIVAS';
    end if;
    insert into public.tentativas_agendamento (ip_hash) values (v_ip);
  end if;
  insert into public.lista_espera (servico_id, profissional_id, dia, cliente_nome, cliente_tel)
  values (p_servico, p_profissional, p_dia, v_nome, v_tel);
  return json_build_object('ok', true, 'ja_estava', false);
end $$;

-- Versões chamadas pelo servidor do site (Cloudflare Pages) depois de conferir o Turnstile.
-- Só a chave secreta (service_role) chama; o IP vem do Cloudflare e não pode ser forjado.
create or replace function public.agendar_verificado(
  p_servico int, p_dia date, p_hora text, p_nome text, p_tel text, p_ip text,
  p_profissional int default null, p_aceita_retorno boolean default false, p_chave uuid default null)
returns json language plpgsql volatile security definer set search_path = '' as $$
begin
  if nullif(btrim(coalesce(p_ip, '')), '') is null or char_length(p_ip) > 64 then raise exception 'IP_INVALIDO'; end if;
  perform set_config('barbearia.ip_verificado', btrim(p_ip), true);
  return public.criar_agendamento(p_servico, p_dia, p_hora, p_nome, p_tel, p_profissional, p_aceita_retorno, p_chave);
end $$;

create or replace function public.entrar_lista_espera_verificado(
  p_servico int, p_dia date, p_nome text, p_tel text, p_ip text,
  p_profissional int default null, p_chave uuid default null)
returns json language plpgsql volatile security definer set search_path = '' as $$
begin
  if nullif(btrim(coalesce(p_ip, '')), '') is null or char_length(p_ip) > 64 then raise exception 'IP_INVALIDO'; end if;
  perform set_config('barbearia.ip_verificado', btrim(p_ip), true);
  return public.entrar_lista_espera(p_servico, p_dia, p_nome, p_tel, p_profissional, p_chave);
end $$;
revoke execute on function public.agendar_verificado(int, date, text, text, text, text, int, boolean, uuid) from public, anon, authenticated;
revoke execute on function public.entrar_lista_espera_verificado(int, date, text, text, text, int, uuid) from public, anon, authenticated;
grant execute on function public.agendar_verificado(int, date, text, text, text, text, int, boolean, uuid) to service_role;
grant execute on function public.entrar_lista_espera_verificado(int, date, text, text, text, int, uuid) to service_role;

-- Parar de receber convites de retorno (botão do WhatsApp ou link)
create or replace function public.sair_dos_convites(p_token uuid) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare v_tel text;
begin
  select cliente_tel into v_tel from public.agendamentos where token = p_token;
  if v_tel is null then raise exception 'NAO_ENCONTRADO'; end if;
  update public.agendamentos set aceita_retorno = false where cliente_tel = v_tel and aceita_retorno;
  update public.mensagens set status = 'cancelada' where destino = v_tel and tipo = 'retorno' and status = 'pendente';
  return json_build_object('ok', true);
end $$;

-- =====================================================================
-- GATILHOS
-- =====================================================================
create or replace function public.tg_agendamento_antes() returns trigger
language plpgsql security definer set search_path = '' as $$
declare dur int; preco int; recalcular boolean; trocou_servico boolean;
begin
  if new.profissional_id is null then
    new.profissional_id := (select id from public.profissionais where ativo order by ordem, id limit 1);
  end if;
  if tg_op = 'INSERT' then
    recalcular := true; trocou_servico := true;
  else
    trocou_servico := new.servico_id is distinct from old.servico_id;
    recalcular := trocou_servico or new.inicio is distinct from old.inicio
               or new.profissional_id is distinct from old.profissional_id;
  end if;

  if new.cliente_tel is not null then
    new.cliente_tel := nullif(public.normalizar_tel(new.cliente_tel), '');
  end if;

  -- Ocupa um período (novo, movido ou reativado): entra na fila da agenda antes de conferir os bloqueios.
  -- Mudanças só de situação (concluir, faltar, cancelar) não precisam esperar.
  if new.status <> 'cancelado' and (recalcular or old.status = 'cancelado') then
    perform public.travar_agenda();
  end if;

  if recalcular or (tg_op = 'UPDATE' and old.status = 'cancelado' and new.status <> 'cancelado') then
    select duracao_min, preco_centavos into dur, preco from public.servicos where id = new.servico_id;
    new.fim := new.inicio + make_interval(mins => dur);
    if trocou_servico then new.preco_centavos := preco; end if;
    if new.status <> 'cancelado' and exists (
         select 1 from public.bloqueios b
          where (b.profissional_id is null or b.profissional_id = new.profissional_id)
            and tstzrange(b.inicio, b.fim, '[)') && tstzrange(new.inicio, new.fim, '[)')) then
      raise exception 'HORARIO_BLOQUEADO';
    end if;
  end if;

  if new.status = 'concluido' then
    new.valor_cobrado_centavos := coalesce(new.valor_cobrado_centavos, new.preco_centavos);
    new.concluido_em := coalesce(new.concluido_em, now());
  else
    new.valor_cobrado_centavos := null;
    new.forma_pagamento := null;
    new.concluido_em := null;
    new.premio_usado := false;
  end if;
  return new;
end $$;

create or replace function public.tg_bloqueio_antes() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public.travar_agenda();
  if exists (select 1 from public.agendamentos a
              where a.status <> 'cancelado'
                and (new.profissional_id is null or a.profissional_id = new.profissional_id)
                and tstzrange(a.inicio, a.fim, '[)') && tstzrange(new.inicio, new.fim, '[)')) then
    raise exception 'CONFLITO_COM_AGENDAMENTO';
  end if;
  return new;
end $$;

-- Avisa até 3 pessoas da fila quando abre vaga num dia
create or replace function public.avisar_fila(p_dia date, p_prof int) returns void
language plpgsql security definer set search_path = '' as $$
declare f record;
begin
  for f in select l.id, l.cliente_tel from public.lista_espera l
            where l.dia = p_dia and l.status = 'aguardando'
              and (l.profissional_id is null or l.profissional_id = p_prof)
            order by l.criado_em limit 3 loop
    update public.lista_espera set status = 'avisado', avisado_em = now() where id = f.id;
    if f.cliente_tel is not null then
      insert into public.mensagens (lista_espera_id, tipo, destino) values (f.id, 'vaga_aberta', f.cliente_tel);
    end if;
  end loop;
end $$;
revoke execute on function public.avisar_fila(date, int) from public, anon, authenticated;

create or replace function public.tg_agendamento_mensagens() returns trigger
language plpgsql security definer set search_path = '' as $$
declare c public.config; v_destino_prof text; v_quando timestamptz; v_aceita boolean;
begin
  select * into c from public.config where id = 1;
  select coalesce(p.whatsapp, c.whatsapp_barbeiro) into v_destino_prof
    from public.profissionais p where p.id = new.profissional_id;
  v_destino_prof := coalesce(v_destino_prof, c.whatsapp_barbeiro);

  if tg_op = 'INSERT' then
    if new.status in ('marcado', 'confirmado') then
      if new.aceita_whatsapp and new.cliente_tel is not null then
        insert into public.mensagens (agendamento_id, tipo, destino) values (new.id, 'confirmacao', new.cliente_tel);
        if public.horario_lembrete(new.inicio) is not null then
          insert into public.mensagens (agendamento_id, tipo, destino, enviar_em)
          values (new.id, 'lembrete', new.cliente_tel, public.horario_lembrete(new.inicio));
        end if;
      end if;
      if new.origem = 'site' then
        insert into public.mensagens (agendamento_id, tipo, destino) values (new.id, 'aviso_barbeiro', v_destino_prof);
      end if;
      -- Marcou de novo: o convite de retorno pendente perde o sentido
      if new.cliente_tel is not null then
        update public.mensagens set status = 'cancelada', erro = 'cliente agendou'
         where destino = new.cliente_tel and tipo = 'retorno' and status = 'pendente';
      end if;
    end if;
    return null;
  end if;

  -- UPDATE
  if new.status in ('cancelado', 'faltou', 'concluido') and old.status in ('marcado', 'confirmado') then
    update public.mensagens set status = 'cancelada'
     where agendamento_id = new.id and status = 'pendente' and tipo = 'lembrete';
  end if;

  if new.status = 'cancelado' and old.status <> 'cancelado' then
    update public.mensagens set status = 'cancelada' where agendamento_id = new.id and status = 'pendente';
    if new.cancelado_por = 'cliente' then
      insert into public.mensagens (agendamento_id, tipo, destino) values (new.id, 'cancelamento', v_destino_prof);
    end if;
    if new.inicio > now() then
      perform public.avisar_fila((new.inicio at time zone c.fuso)::date, new.profissional_id);
    end if;

  elsif new.inicio is distinct from old.inicio and new.status in ('marcado', 'confirmado') then
    update public.mensagens
       set enviar_em = coalesce(public.horario_lembrete(new.inicio), enviar_em),
           status = case when public.horario_lembrete(new.inicio) is null then 'cancelada' else status end
     where agendamento_id = new.id and tipo = 'lembrete' and status = 'pendente';
    if new.remarcacoes > old.remarcacoes then
      -- Remarcado pelo cliente: nova confirmação para ele, aviso para o profissional
      if new.aceita_whatsapp and new.cliente_tel is not null then
        insert into public.mensagens (agendamento_id, tipo, destino) values (new.id, 'confirmacao', new.cliente_tel);
        if not exists (select 1 from public.mensagens where agendamento_id = new.id and tipo = 'lembrete' and status = 'pendente')
           and public.horario_lembrete(new.inicio) is not null then
          insert into public.mensagens (agendamento_id, tipo, destino, enviar_em)
          values (new.id, 'lembrete', new.cliente_tel, public.horario_lembrete(new.inicio));
        end if;
      end if;
      insert into public.mensagens (agendamento_id, tipo, destino) values (new.id, 'remarcado', v_destino_prof);
    end if;
    -- O horário antigo ficou livre: avisa a fila daquele dia
    if old.inicio > now() then
      perform public.avisar_fila((old.inicio at time zone c.fuso)::date, old.profissional_id);
    end if;
  end if;

  -- Atendimento concluído: convite de retorno e pedido de avaliação
  if new.status = 'concluido' and old.status <> 'concluido' and new.cliente_tel is not null then
    if c.retorno_dias > 0 then
      select a.aceita_retorno into v_aceita from public.agendamentos a
       where a.cliente_tel = new.cliente_tel and a.origem = 'site'
       order by a.criado_em desc limit 1;
      update public.mensagens set status = 'cancelada', erro = 'substituida'
       where destino = new.cliente_tel and tipo = 'retorno' and status = 'pendente';
      if coalesce(v_aceita, false) then
        insert into public.mensagens (agendamento_id, tipo, destino, enviar_em)
        values (new.id, 'retorno', new.cliente_tel,
                (((new.inicio at time zone c.fuso)::date + c.retorno_dias) + time '10:00') at time zone c.fuso);
      end if;
    end if;
    if c.pedir_avaliacao and c.link_avaliacao <> '' and new.aceita_whatsapp
       and not exists (select 1 from public.mensagens where destino = new.cliente_tel and tipo = 'avaliacao') then
      v_quando := public.hora_comercial(greatest(new.fim, now()) + interval '2 hours');
      insert into public.mensagens (agendamento_id, tipo, destino, enviar_em) values (new.id, 'avaliacao', new.cliente_tel, v_quando);
    end if;
  elsif old.status = 'concluido' and new.status <> 'concluido' then
    update public.mensagens set status = 'cancelada', erro = 'atendimento desfeito'
     where agendamento_id = new.id and tipo in ('retorno', 'avaliacao') and status = 'pendente';
  end if;
  return null;
end $$;

-- =====================================================================
-- FILA DO ROBÔ DE ENVIO (só a Edge Function chama)
-- =====================================================================
create or replace function public.dados_mensagem(p_id bigint) returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'cliente_nome', coalesce(a.cliente_nome, l.cliente_nome),
    'cliente_tel', coalesce(a.cliente_tel, l.cliente_tel),
    'servico', s.nome, 'preco_centavos', coalesce(a.preco_centavos, s.preco_centavos),
    'inicio', a.inicio, 'token', a.token, 'dia', l.dia,
    'profissional', p.nome,
    'mostrar_profissional', (select count(*) > 1 from public.profissionais where ativo),
    'barbearia', c.nome, 'endereco', c.endereco, 'fuso', c.fuso,
    'link_avaliacao', c.link_avaliacao, 'retorno_dias', c.retorno_dias)
  from public.mensagens m
  left join public.agendamentos a on a.id = m.agendamento_id
  left join public.lista_espera l on l.id = m.lista_espera_id
  left join public.servicos s on s.id = coalesce(a.servico_id, l.servico_id)
  left join public.profissionais p on p.id = coalesce(a.profissional_id, l.profissional_id)
  cross join public.config c
  where m.id = p_id and c.id = 1;
$$;
revoke execute on function public.dados_mensagem(bigint) from public, anon, authenticated;

-- Descarta mensagens que perderam o sentido (usada pelo robô e pela tela manual)
create or replace function public.limpar_mensagens_vencidas() returns void
language sql volatile security definer set search_path = '' as $$
  update public.mensagens m set status = 'cancelada', erro = 'expirada'
   where m.status = 'pendente'
     and ((m.tipo in ('confirmacao', 'aviso_barbeiro', 'cancelamento', 'remarcado')
           and m.enviar_em < now() - interval '2 hours')
       or (m.tipo = 'lembrete' and exists (
             select 1 from public.agendamentos a where a.id = m.agendamento_id and a.inicio < now()))
       or (m.tipo = 'vaga_aberta' and (m.enviar_em < now() - interval '3 hours' or exists (
             select 1 from public.lista_espera l cross join public.config c
              where c.id = 1 and l.id = m.lista_espera_id and l.dia < (now() at time zone c.fuso)::date)))
       or (m.tipo = 'avaliacao' and m.enviar_em < now() - interval '3 days')
       or (m.tipo = 'retorno' and (m.enviar_em < now() - interval '3 days' or exists (
             select 1 from public.agendamentos f
              where f.cliente_tel = m.destino and f.status in ('marcado', 'confirmado') and f.inicio > now()))));
$$;
revoke execute on function public.limpar_mensagens_vencidas() from public, anon, authenticated;

create or replace function public.pegar_mensagens(p_limite int default 20)
returns table (id bigint, tipo text, destino text, tentativas int, dados json)
language plpgsql volatile security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.limpar_mensagens_vencidas();
  update public.mensagens m set status = 'pendente'
   where m.status = 'enviando' and m.travada_em < now() - interval '10 minutes';
  return query
  with alvo as (
    select m.id as mid from public.mensagens m
     where m.status = 'pendente' and m.enviar_em <= now() and m.tentativas < 5
     order by m.enviar_em limit p_limite
     for update skip locked
  ), upd as (
    update public.mensagens m
       set status = 'enviando', travada_em = now(), tentativas = m.tentativas + 1
      from alvo where m.id = alvo.mid
    returning m.id, m.tipo, m.destino, m.tentativas
  )
  select u.id, u.tipo, u.destino, u.tentativas, public.dados_mensagem(u.id) from upd u;
end $$;
revoke execute on function public.pegar_mensagens(int) from public, anon, authenticated;
grant execute on function public.pegar_mensagens(int) to service_role;

-- =====================================================================
-- FUNÇÕES DO BARBEIRO (todas conferem is_admin)
-- =====================================================================

-- Enquanto o WhatsApp automático não está ligado: mensagens que o barbeiro
-- envia com um toque (convite de retorno, pedido de avaliação, vaga aberta)
create or replace function public.mensagens_manuais() returns json
language plpgsql volatile security definer set search_path = '' as $$
declare r json;
begin
  if not public.is_admin() then raise exception 'SEM_PERMISSAO'; end if;
  perform public.limpar_mensagens_vencidas();
  select coalesce(json_agg(x order by x.enviar_em), '[]'::json) into r from (
    select m.id, m.tipo, m.destino, m.enviar_em, public.dados_mensagem(m.id) as dados
      from public.mensagens m
     where m.status = 'pendente' and m.enviar_em <= now()
       and m.tipo in ('retorno', 'avaliacao', 'vaga_aberta')
     limit 30) x;
  return r;
end $$;

create or replace function public.marcar_mensagem(p_id bigint, p_enviada boolean) returns json
language plpgsql volatile security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'SEM_PERMISSAO'; end if;
  update public.mensagens
     set status = (case when p_enviada then 'enviada' else 'cancelada' end)::public.status_msg,
         enviada_em = case when p_enviada then now() end,
         erro = case when p_enviada then 'enviada à mão' else 'descartada pelo barbeiro' end
   where id = p_id and status = 'pendente';
  return json_build_object('ok', found);
end $$;

create or replace function public.fidelidade_cliente(p_tel text) returns json
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'SEM_PERMISSAO'; end if;
  return public.fidelidade_de(public.normalizar_tel(p_tel));
end $$;

-- Relatório: tudo do gestao.sql + números por profissional e resultados do app
create or replace function public.relatorio_extra(p_ini date, p_fim date) returns json
language plpgsql stable security definer set search_path = '' as $$
declare c public.config; v_ini timestamptz; v_fim timestamptz; r json;
begin
  if not public.is_admin() then raise exception 'SEM_PERMISSAO'; end if;
  if p_ini is null or p_fim is null or p_fim < p_ini or p_fim - p_ini > 366 then raise exception 'PERIODO_INVALIDO'; end if;
  select * into c from public.config where id = 1;
  v_ini := p_ini::timestamp at time zone c.fuso;
  v_fim := (p_fim + 1)::timestamp at time zone c.fuso;
  with base as (select * from public.agendamentos where inicio >= v_ini and inicio < v_fim),
       msgs as (select * from public.mensagens where status = 'enviada' and enviada_em >= v_ini and enviada_em < v_fim)
  select json_build_object(
    'por_profissional', (select coalesce(json_agg(x order by x.receita desc nulls last), '[]'::json) from (
        select p.id, p.nome,
               count(b.id) filter (where b.status = 'concluido') as atendimentos,
               coalesce(sum(b.valor_cobrado_centavos) filter (where b.status = 'concluido'), 0) as receita,
               count(b.id) filter (where b.status = 'faltou') as faltas
          from public.profissionais p left join base b on b.profissional_id = p.id
         where p.ativo or b.id is not null
         group by p.id, p.nome) x),
    'app', json_build_object(
        'agendados_pelo_link', (select count(*) from base where origem = 'site' and status <> 'cancelado'),
        'remarcados_pelo_link', (select count(*) from base where remarcacoes > 0),
        'cancelados_pelo_link', (select count(*) from base where status = 'cancelado' and cancelado_por = 'cliente'),
        'vagas_preenchidas_fila', (select count(*) from base where via_lista_espera and status <> 'cancelado'),
        'na_fila_agora', (select count(*) from public.lista_espera l
                           where l.status = 'aguardando' and l.dia >= (now() at time zone c.fuso)::date),
        'lembretes_enviados', (select count(*) from msgs where tipo = 'lembrete'),
        'convites_retorno', (select count(*) from msgs where tipo = 'retorno'),
        'voltaram_apos_convite', (select count(distinct b.id) from public.agendamentos b
                                    where b.criado_em >= v_ini and b.criado_em < v_fim and b.status <> 'cancelado'
                                      and exists (select 1 from public.mensagens m
                                                   where m.tipo = 'retorno' and m.status = 'enviada' and m.destino = b.cliente_tel
                                                     and m.enviada_em < b.criado_em and m.enviada_em > b.criado_em - interval '21 days')),
        'avaliacoes_pedidas', (select count(*) from msgs where tipo = 'avaliacao'),
        'premios_usados', (select count(*) from base where premio_usado and status = 'concluido'))
  ) into r;
  return r;
end $$;

-- Minutos em que a agenda esteve aberta no período, somando cada profissional
-- e usando o horário das datas especiais (base da "Agenda ocupada" na Gestão)
create or replace function public.minutos_disponiveis(p_ini date, p_fim date) returns numeric
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(
           case when e.dia is not null
                then (public.min_do_dia(e.fecha) - public.min_do_dia(e.abre))
                     * (select count(*) from public.profissionais p where p.ativo)
                else (public.min_do_dia(c.fecha) - public.min_do_dia(c.abre)
                      - coalesce(public.min_do_dia(c.almoco_fim) - public.min_do_dia(c.almoco_ini), 0))
                     * (select count(*) from public.profissionais p where p.ativo
                         and extract(dow from g.d)::int = any (coalesce(nullif(p.dias_semana, '{}'), c.dias_semana)))
           end), 0)
    from generate_series(p_ini, p_fim, interval '1 day') g(d)
    cross join public.config c
    left join public.datas_especiais e on e.dia = g.d::date
   where c.id = 1;
$$;
revoke execute on function public.minutos_disponiveis(date, date) from public, anon, authenticated;

-- Fila de espera de um dia (para a agenda do barbeiro)
create or replace function public.fila_do_dia(p_dia date) returns json
language plpgsql stable security definer set search_path = '' as $$
declare r json;
begin
  if not public.is_admin() then raise exception 'SEM_PERMISSAO'; end if;
  select coalesce(json_agg(x order by x.criado_em), '[]'::json) into r from (
    select l.id, l.cliente_nome, l.cliente_tel, l.status, l.criado_em, l.avisado_em,
           s.nome as servico, p.nome as profissional
      from public.lista_espera l
      join public.servicos s on s.id = l.servico_id
      left join public.profissionais p on p.id = l.profissional_id
     where l.dia = p_dia and l.status in ('aguardando', 'avisado')) x;
  return r;
end $$;

-- LGPD: a exclusão passa a apagar também a fila de espera
create or replace function public.excluir_dados_cliente(p_tel text) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare v_tel text; v_qtd int;
begin
  if not public.is_admin() then raise exception 'SEM_PERMISSAO'; end if;
  v_tel := public.normalizar_tel(p_tel);
  update public.agendamentos set status = 'cancelado', cancelado_por = 'barbeiro'
   where cliente_tel = v_tel and status in ('marcado', 'confirmado');
  update public.mensagens set status = 'cancelada' where status = 'pendente' and destino = v_tel;
  update public.mensagens set destino = 'removido' where destino = v_tel;
  delete from public.lista_espera where cliente_tel = v_tel;
  delete from public.aparelhos where tel = v_tel;
  delete from public.codigos_verificacao where tel = v_tel;
  update public.agendamentos set cliente_nome = 'Cliente removido', cliente_tel = null, aceita_retorno = false
   where cliente_tel = v_tel;
  get diagnostics v_qtd = row_count;
  return json_build_object('registros', v_qtd);
end $$;

-- =====================================================================
-- CONFIRMAÇÃO POR CÓDIGO: funções
-- =====================================================================

-- Gera o código (6 dígitos). Só o robô "enviar-codigo" chama, e é ele que
-- manda pelo WhatsApp: o código em texto nunca fica gravado no banco.
create or replace function public.gerar_codigo(p_tel text, p_ip text default null) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare v_tel text; v_ip text; v_codigo text; v_id uuid := gen_random_uuid();
begin
  if not (select confirmar_por_codigo from public.config where id = 1) then raise exception 'CODIGO_DESLIGADO'; end if;
  v_tel := public.normalizar_tel(p_tel);
  if v_tel !~ '^55[1-9][0-9][0-9]{8,9}$' then raise exception 'TELEFONE_INVALIDO'; end if;
  v_ip := case when nullif(btrim(coalesce(p_ip, '')), '') is null then null
               else encode(sha256(convert_to(btrim(p_ip) || ':codigo', 'UTF8')), 'hex') end;

  -- Limites: protegem o WhatsApp de terceiros contra bombardeio e o bolso da barbearia
  if exists (select 1 from public.codigos_verificacao where tel = v_tel and criado_em > now() - interval '30 seconds') then
    raise exception 'AGUARDE_PARA_REENVIAR';
  end if;
  if (select count(*) from public.codigos_verificacao where tel = v_tel and criado_em > now() - interval '15 minutes') >= 3
     or (select count(*) from public.codigos_verificacao where tel = v_tel and criado_em > now() - interval '1 day') >= 8
     or (v_ip is not null and (select count(*) from public.codigos_verificacao where ip_hash = v_ip and criado_em > now() - interval '1 hour') >= 10)
     or (select count(*) from public.codigos_verificacao where criado_em > now() - interval '1 hour') >= 200 then
    raise exception 'MUITAS_TENTATIVAS';
  end if;

  -- 6 dígitos a partir de um número aleatório seguro (gen_random_uuid usa o gerador criptográfico)
  v_codigo := lpad(((('x' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))::bit(48)::bigint) % 1000000)::text, 6, '0');
  insert into public.codigos_verificacao (id, tel, codigo_hash, ip_hash, expira_em)
  values (v_id, v_tel, encode(sha256(convert_to(v_codigo || ':' || v_id::text, 'UTF8')), 'hex'), v_ip, now() + interval '10 minutes');
  delete from public.codigos_verificacao where criado_em < now() - interval '2 days';
  return json_build_object('id', v_id, 'tel', v_tel, 'codigo', v_codigo);
end $$;

-- Inutiliza um código que o WhatsApp não conseguiu entregar.
-- Ele continua contando nos limites, para ninguém usar números inválidos como brecha.
create or replace function public.descartar_codigo(p_id uuid) returns void
language sql volatile security definer set search_path = '' as $$
  update public.codigos_verificacao set usado = true where id = p_id;
$$;

-- O cliente digita o código: devolve a chave do aparelho (vale 90 dias)
create or replace function public.confirmar_codigo(p_tel text, p_codigo text) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare v_tel text; v public.codigos_verificacao; v_chave uuid := gen_random_uuid(); v_expira timestamptz := now() + interval '90 days';
begin
  v_tel := public.normalizar_tel(p_tel);
  select * into v from public.codigos_verificacao
   where tel = v_tel and not usado and expira_em > now()
   order by criado_em desc limit 1 for update;
  if not found then raise exception 'CODIGO_EXPIRADO'; end if;
  if v.tentativas >= 5 then raise exception 'CODIGO_BLOQUEADO'; end if;
  if coalesce(p_codigo, '') !~ '^[0-9]{6}$'
     or encode(sha256(convert_to(p_codigo || ':' || v.id::text, 'UTF8')), 'hex') <> v.codigo_hash then
    update public.codigos_verificacao set tentativas = tentativas + 1 where id = v.id;
    -- o raise desfaria a contagem: por isso o erro volta como resposta, não como exceção
    return json_build_object('ok', false, 'erro', case when v.tentativas + 1 >= 5 then 'CODIGO_BLOQUEADO' else 'CODIGO_ERRADO' end,
                             'restantes', greatest(0, 4 - v.tentativas));
  end if;
  update public.codigos_verificacao set usado = true where id = v.id;
  insert into public.aparelhos (chave_hash, tel, expira_em)
  values (encode(sha256(convert_to(v_chave::text, 'UTF8')), 'hex'), v_tel, v_expira);
  -- no máximo 5 celulares lembrados por número
  delete from public.aparelhos where tel = v_tel and chave_hash not in
    (select chave_hash from public.aparelhos where tel = v_tel order by criado_em desc limit 5);
  delete from public.aparelhos where expira_em < now();
  return json_build_object('ok', true, 'chave', v_chave, 'tel', v_tel, 'expira_em', v_expira);
end $$;

-- Telefone dono de uma chave válida (interno)
create or replace function public.tel_da_chave(p_chave uuid) returns text
language sql stable security definer set search_path = '' as $$
  select tel from public.aparelhos
   where chave_hash = encode(sha256(convert_to(coalesce(p_chave::text, ''), 'UTF8')), 'hex') and expira_em > now();
$$;

-- "Meus horários": próximos e últimos atendimentos de quem confirmou o número neste celular
create or replace function public.meus_horarios(p_chave uuid) returns json
language plpgsql stable security definer set search_path = '' as $$
declare v_tel text; c public.config;
begin
  v_tel := public.tel_da_chave(p_chave);
  if v_tel is null then raise exception 'CODIGO_NECESSARIO'; end if;
  select * into c from public.config where id = 1;
  return json_build_object(
    'tel', v_tel,
    'nome', (select split_part(cliente_nome, ' ', 1) from public.agendamentos where cliente_tel = v_tel order by criado_em desc limit 1),
    'proximos', (select coalesce(json_agg(x order by x.inicio), '[]'::json) from (
        select a.token, a.inicio, a.fim, a.status, s.nome as servico, p.nome as profissional
          from public.agendamentos a join public.servicos s on s.id = a.servico_id
          join public.profissionais p on p.id = a.profissional_id
         where a.cliente_tel = v_tel and a.status in ('marcado', 'confirmado') and a.inicio > now()) x),
    'ultimos', (select coalesce(json_agg(x order by x.inicio desc), '[]'::json) from (
        select a.inicio, s.nome as servico, p.nome as profissional
          from public.agendamentos a join public.servicos s on s.id = a.servico_id
          join public.profissionais p on p.id = a.profissional_id
         where a.cliente_tel = v_tel and a.status = 'concluido'
         order by a.inicio desc limit 5) x),
    'mostrar_profissional', (select count(*) > 1 from public.profissionais where ativo),
    'fidelidade', case when c.fidelidade_meta > 0 then public.fidelidade_de(v_tel) end);
end $$;

-- "Sair deste celular"
create or replace function public.sair_do_aparelho(p_chave uuid) returns json
language sql volatile security definer set search_path = '' as $$
  with x as (delete from public.aparelhos
              where chave_hash = encode(sha256(convert_to(coalesce(p_chave::text, ''), 'UTF8')), 'hex') returning 1)
  select json_build_object('ok', (select count(*) from x) > 0);
$$;

alter table public.codigos_verificacao enable row level security;  -- sem regras: ninguém lê pelo site
alter table public.aparelhos           enable row level security;  -- sem regras: ninguém lê pelo site
revoke execute on function public.gerar_codigo(text, text)       from public, anon, authenticated;
revoke execute on function public.descartar_codigo(uuid)         from public, anon, authenticated;
revoke execute on function public.tel_da_chave(uuid)             from public, anon, authenticated;
revoke execute on function public.confirmar_codigo(text, text)   from public;
revoke execute on function public.meus_horarios(uuid)            from public;
revoke execute on function public.sair_do_aparelho(uuid)         from public;
grant execute on function public.gerar_codigo(text, text)        to service_role;
grant execute on function public.descartar_codigo(uuid)          to service_role;
grant execute on function public.confirmar_codigo(text, text)    to anon, authenticated;
grant execute on function public.meus_horarios(uuid)             to anon, authenticated;
grant execute on function public.sair_do_aparelho(uuid)          to anon, authenticated;

-- =====================================================================
-- REGRAS DE ACESSO
-- =====================================================================
alter table public.profissionais enable row level security;
alter table public.lista_espera  enable row level security;
alter table public.datas_especiais enable row level security;
drop policy if exists "admin gerencia profissionais" on public.profissionais;
drop policy if exists "admin gerencia lista_espera"  on public.lista_espera;
drop policy if exists "admin gerencia datas_especiais" on public.datas_especiais;
create policy "admin gerencia profissionais" on public.profissionais for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin gerencia lista_espera"  on public.lista_espera  for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin gerencia datas_especiais" on public.datas_especiais for all to authenticated using (public.is_admin()) with check (public.is_admin());

revoke execute on function public.info_publica()                                         from public;
revoke execute on function public.horarios_livres(int, date, int)                        from public;
revoke execute on function public.proximos_horarios(int, int, int)                       from public;
revoke execute on function public.criar_agendamento(int, date, text, text, text, int, boolean, uuid) from public;
revoke execute on function public.ver_agendamento(uuid)                                  from public;
revoke execute on function public.horarios_para_remarcar(uuid, date)                     from public;
revoke execute on function public.remarcar_agendamento(uuid, date, text)                 from public;
revoke execute on function public.entrar_lista_espera(int, date, text, text, int, uuid)        from public;
revoke execute on function public.sair_dos_convites(uuid)                                from public;
revoke execute on function public.mensagens_manuais()                                    from public, anon;
revoke execute on function public.marcar_mensagem(bigint, boolean)                       from public, anon;
revoke execute on function public.fidelidade_cliente(text)                               from public, anon;
revoke execute on function public.relatorio_extra(date, date)                            from public, anon;
revoke execute on function public.fila_do_dia(date)                                      from public, anon;
revoke execute on function public.excluir_dados_cliente(text)                            from public, anon;

grant execute on function public.info_publica()                                         to anon, authenticated;
grant execute on function public.horarios_livres(int, date, int)                        to anon, authenticated;
grant execute on function public.proximos_horarios(int, int, int)                       to anon, authenticated;
grant execute on function public.criar_agendamento(int, date, text, text, text, int, boolean, uuid) to anon, authenticated;
grant execute on function public.ver_agendamento(uuid)                                  to anon, authenticated;
grant execute on function public.horarios_para_remarcar(uuid, date)                     to anon, authenticated;
grant execute on function public.remarcar_agendamento(uuid, date, text)                 to anon, authenticated;
grant execute on function public.entrar_lista_espera(int, date, text, text, int, uuid)        to anon, authenticated;
grant execute on function public.sair_dos_convites(uuid)                                to anon, authenticated;
grant execute on function public.mensagens_manuais()                                    to authenticated;
grant execute on function public.marcar_mensagem(bigint, boolean)                       to authenticated;
grant execute on function public.fidelidade_cliente(text)                               to authenticated;
grant execute on function public.relatorio_extra(date, date)                            to authenticated;
grant execute on function public.fila_do_dia(date)                                      to authenticated;
grant execute on function public.excluir_dados_cliente(text)                            to authenticated;

-- =====================================================================
-- PERMISSÕES DAS TABELAS (explícitas: não dependem dos padrões do Supabase)
-- Visitante (anon) não toca em nenhuma tabela: tudo passa pelas funções acima.
-- O barbeiro (authenticated) só alcança as linhas que a RLS libera para admins.
-- =====================================================================
revoke all on all tables    in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
grant select, update on public.config to authenticated;
grant select, insert, update, delete on public.servicos, public.agendamentos, public.bloqueios,
  public.profissionais, public.lista_espera, public.datas_especiais to authenticated;
grant select on public.mensagens, public.admins to authenticated;
grant usage, select on sequence public.servicos_id_seq, public.profissionais_id_seq to authenticated;
-- Robôs do WhatsApp (Edge Functions com a chave service_role)
grant all on all tables    in schema public to service_role;
grant all on all sequences in schema public to service_role;
-- Funções que os robôs chamam com a chave service_role
grant execute on function public.cancelar_agendamento(uuid) to service_role;
grant execute on function public.sair_dos_convites(uuid)    to service_role;
