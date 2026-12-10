-- =====================================================================
-- OPÇÕES DE UM SERVIÇO (subserviços), cada uma com preço e duração próprios
-- Rodar depois do cliente-pelo-celular.sql. Pode rodar mais de uma vez.
--
-- Exemplo: "Barba" R$ 40 (30 min) ganha a opção "Só o pezinho" R$ 20 (15 min).
-- No agendamento o cliente vê "Barba · a partir de R$ 20" e escolhe a opção.
--
-- Como funciona: cada opção é um serviço normal, ligado ao serviço principal
-- (pai_id). Assim horários, preço, agenda, relatórios e mensagens continuam
-- funcionando sem mudança. O nome da opção fica "Barba · Só o pezinho" em
-- todo lugar, montado sozinho a partir do nome do serviço principal.
-- Serviços sem opções continuam exatamente como antes.
-- =====================================================================

alter table public.servicos add column if not exists pai_id   int references public.servicos;
alter table public.servicos add column if not exists variacao text;
create index if not exists servicos_pai_idx on public.servicos (pai_id);

-- Confere a opção e monta o nome completo ("Barba · Só o pezinho")
create or replace function public.tg_servico_variacao() returns trigger
language plpgsql set search_path = '' as $$
declare pai public.servicos;
begin
  if new.pai_id is null then
    new.variacao := null;
    return new;
  end if;
  if new.pai_id = new.id then raise exception 'VARIACAO_INVALIDA'; end if;
  select * into pai from public.servicos where id = new.pai_id;
  -- Só um nível: a opção fica embaixo de um serviço principal, nunca de outra opção
  if not found or pai.pai_id is not null then raise exception 'VARIACAO_INVALIDA'; end if;
  if tg_op = 'UPDATE' and exists (select 1 from public.servicos f where f.pai_id = new.id) then
    raise exception 'VARIACAO_INVALIDA';
  end if;
  new.variacao := left(btrim(regexp_replace(coalesce(nullif(btrim(new.variacao), ''), new.nome, ''), '\s+', ' ', 'g')), 40);
  if length(new.variacao) < 2 then raise exception 'VARIACAO_INVALIDA'; end if;
  new.nome := pai.nome || ' · ' || new.variacao;
  return new;
end $$;

drop trigger if exists servico_variacao on public.servicos;
create trigger servico_variacao before insert or update on public.servicos
  for each row execute function public.tg_servico_variacao();

-- Renomeou o serviço principal: as opções acompanham
create or replace function public.tg_servico_renomeado() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.nome is distinct from old.nome then
    update public.servicos set nome = nome where pai_id = new.id;
  end if;
  return null;
end $$;

drop trigger if exists servico_renomeado on public.servicos;
create trigger servico_renomeado after update of nome on public.servicos
  for each row when (new.pai_id is null) execute function public.tg_servico_renomeado();

revoke execute on function public.tg_servico_variacao()  from public, anon, authenticated;
revoke execute on function public.tg_servico_renomeado() from public, anon, authenticated;

-- Informações públicas: agora com as opções de cada serviço.
-- Opção de serviço principal desligado também some.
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
                    'duracao_min', s.duracao_min, 'preco_centavos', s.preco_centavos,
                    'pai_id', s.pai_id, 'variacao', s.variacao)
                    order by coalesce(pai.ordem, s.ordem), coalesce(s.pai_id, s.id), s.pai_id nulls first, s.ordem, s.id), '[]'::json)
                   from public.servicos s left join public.servicos pai on pai.id = s.pai_id
                  where s.ativo and (s.pai_id is null or pai.ativo)))
  from public.config c where c.id = 1;
$$;

-- Agendar uma opção de serviço principal desligado também é recusado
create or replace function public.tg_agendamento_servico_ativo() returns trigger
language plpgsql set search_path = '' as $$
begin
  if public.is_admin() then return new; end if; -- o barbeiro pode lançar qualquer serviço
  if exists (select 1 from public.servicos s join public.servicos pai on pai.id = s.pai_id
              where s.id = new.servico_id and not pai.ativo) then
    raise exception 'SERVICO_INVALIDO';
  end if;
  return new;
end $$;
revoke execute on function public.tg_agendamento_servico_ativo() from public, anon, authenticated;

drop trigger if exists agendamento_servico_ativo on public.agendamentos;
create trigger agendamento_servico_ativo before insert on public.agendamentos
  for each row execute function public.tg_agendamento_servico_ativo();
