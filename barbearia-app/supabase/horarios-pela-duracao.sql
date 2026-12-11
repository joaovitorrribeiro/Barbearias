-- =====================================================================
-- HORÁRIOS PELA DURAÇÃO DO SERVIÇO (rodar depois do subservicos.sql)
--
-- Antes: todo serviço aparecia numa grade fixa (de 30 em 30 min), mesmo
-- o Corte de 45 min ou a Barba de 15 min.
-- Agora (padrão): os horários seguem a duração do serviço e começam logo
-- depois de cada atendimento ou bloqueio, sem deixar buraco na agenda.
--   Corte 45 min, agenda vazia: 09:00, 09:45, 10:30, 11:15 · 13:00, 13:45...
--   Barba 15 min:               09:00, 09:15, 09:30...
--   Com um corte marcado às 11:11 (lançado pelo barbeiro), o próximo
--   horário começa às 12:00 (11:56 arredondado para 5 min).
-- A grade fixa continua existindo: em Ajustes → Regras → "Horários oferecidos".
--
-- Também cria horarios_barbeiro(): os horários que cabem na agenda do dia
-- para o "Novo atendimento" do barbeiro, inclusive os que já passaram.
-- Pode ser rodado num banco em uso.
-- =====================================================================

alter table public.config add column if not exists horarios_pela_duracao boolean not null default true;

-- Núcleo: horários de um profissional num dia.
-- p_regras = true  → regras do cliente (antecedência, dias à frente, nada no passado)
-- p_regras = false → barbeiro lançando na agenda (qualquer dia, inclusive o que já passou)
create or replace function public.horarios_calcular(p_servico int, p_dia date, p_prof int,
                                                    p_ignorar uuid, p_regras boolean)
returns table (hora text)
language plpgsql stable security definer set search_path = '' as $$
declare
  c public.config; s public.servicos; e public.datas_especiais; hoje date;
  m int; ini timestamptz; fim timestamptz; a_ini int; a_fim int; v_abre time; v_fecha time;
  m_abre int; m_fecha int; dia_ini timestamptz; dia_fim timestamptz;
  ancoras int[]; ancora int; achados int[] := '{}';
begin
  select * into c from public.config where id = 1;
  select * into s from public.servicos where id = p_servico and ativo;
  if not found or p_dia is null then return; end if;
  hoje := (now() at time zone c.fuso)::date;
  if p_regras and (p_dia < hoje or p_dia > hoje + c.dias_a_frente) then return; end if;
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
  m_abre := public.min_do_dia(v_abre); m_fecha := public.min_do_dia(v_fecha);

  if not c.horarios_pela_duracao then
    -- Grade fixa (como era antes)
    select array_agg(g) into achados from generate_series(m_abre, m_fecha - s.duracao_min, c.passo_min) g;
  else
    -- Pela duração: cada trecho livre começa na abertura, na volta do almoço ou no fim
    -- de um atendimento/bloqueio (arredondado para cima, de 5 em 5 min) e segue de
    -- duração em duração até esbarrar em algo.
    dia_ini := p_dia::timestamp at time zone c.fuso;
    dia_fim := (p_dia + 1)::timestamp at time zone c.fuso;
    select array_agg(distinct x order by x) into ancoras from (
      select m_abre as x
      union select a_fim where a_fim is not null
      union select ceil(extract(epoch from (a.fim at time zone c.fuso) - p_dia::timestamp) / 300.0)::int * 5
        from public.agendamentos a
       where a.status <> 'cancelado' and a.profissional_id = p_prof and a.id is distinct from p_ignorar
         and a.fim > dia_ini and a.fim < dia_fim
      union select ceil(extract(epoch from (b.fim at time zone c.fuso) - p_dia::timestamp) / 300.0)::int * 5
        from public.bloqueios b
       where (b.profissional_id is null or b.profissional_id = p_prof)
         and b.fim > dia_ini and b.fim < dia_fim
    ) t where x >= m_abre and x < m_fecha;
    foreach ancora in array coalesce(ancoras, '{}') loop
      m := ancora;
      while m + s.duracao_min <= m_fecha loop
        exit when a_ini is not null and m < a_fim and m + s.duracao_min > a_ini;
        ini := (p_dia::timestamp + make_interval(mins => m)) at time zone c.fuso;
        exit when public.periodo_ocupado(ini, ini + make_interval(mins => s.duracao_min), p_prof, p_ignorar);
        achados := achados || m;
        m := m + s.duracao_min;
      end loop;
    end loop;
  end if;

  for m in select distinct x from unnest(coalesce(achados, '{}')) x order by 1 loop
    if a_ini is not null and m < a_fim and m + s.duracao_min > a_ini then continue; end if;
    ini := (p_dia::timestamp + make_interval(mins => m)) at time zone c.fuso;
    fim := ini + make_interval(mins => s.duracao_min);
    if p_regras and ini < now() + make_interval(mins => c.antecedencia_min) then continue; end if;
    if public.periodo_ocupado(ini, fim, p_prof, p_ignorar) then continue; end if;
    hora := lpad((m / 60)::text, 2, '0') || ':' || lpad((m % 60)::text, 2, '0');
    return next;
  end loop;
end $$;

-- O que o cliente vê (mesma assinatura de antes: agendar, remarcar e "qualquer um" seguem iguais)
create or replace function public.horarios_prof(p_servico int, p_dia date, p_prof int, p_ignorar uuid default null)
returns table (hora text)
language sql stable security definer set search_path = '' as $$
  select h.hora from public.horarios_calcular(p_servico, p_dia, p_prof, p_ignorar, true) h;
$$;

-- Novo atendimento do barbeiro: horários que cabem no dia, inclusive os que já passaram.
-- p_prof vazio = primeiro profissional ativo (como no lançamento).
create or replace function public.horarios_barbeiro(p_servico int, p_dia date, p_prof int default null)
returns table (hora text)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'SEM_PERMISSAO'; end if;
  if p_prof is null then
    select id into p_prof from public.profissionais where ativo order by ordem, id limit 1;
  end if;
  return query select h.hora from public.horarios_calcular(p_servico, p_dia, p_prof, null, false) h;
end $$;

revoke execute on function public.horarios_calcular(int, date, int, uuid, boolean) from public, anon, authenticated;
revoke execute on function public.horarios_prof(int, date, int, uuid)             from public, anon, authenticated;
revoke execute on function public.horarios_barbeiro(int, date, int)               from public, anon;
grant  execute on function public.horarios_barbeiro(int, date, int)               to authenticated;
