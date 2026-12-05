-- =====================================================================
-- BARBEARIA · GESTÃO (rodar DEPOIS do schema.sql)
-- Pode ser rodado em um banco que já está em uso: não apaga nada.
--
-- Acrescenta:
--  * preço guardado no próprio agendamento (mudar a tabela de preços
--    não altera o histórico)
--  * valor cobrado, desconto e forma de pagamento no fechamento
--  * atendimento avulso sem telefone (cliente que chegou na hora)
--  * relatórios para a área de gestão (só o barbeiro acessa)
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. NOVAS COLUNAS
-- ---------------------------------------------------------------------
alter table public.agendamentos
  add column if not exists preco_centavos         int,
  add column if not exists valor_cobrado_centavos int,
  add column if not exists forma_pagamento        text,
  add column if not exists concluido_em           timestamptz;

update public.agendamentos a
   set preco_centavos = s.preco_centavos
  from public.servicos s
 where s.id = a.servico_id and a.preco_centavos is null;

update public.agendamentos
   set valor_cobrado_centavos = preco_centavos, concluido_em = coalesce(concluido_em, fim)
 where status = 'concluido' and valor_cobrado_centavos is null;

alter table public.agendamentos alter column preco_centavos set not null;

alter table public.agendamentos drop constraint if exists agendamentos_valor_cobrado_check;
alter table public.agendamentos add constraint agendamentos_valor_cobrado_check
  check (valor_cobrado_centavos is null or valor_cobrado_centavos between 0 and 10000000);

alter table public.agendamentos drop constraint if exists agendamentos_forma_pagamento_check;
alter table public.agendamentos add constraint agendamentos_forma_pagamento_check
  check (forma_pagamento is null or forma_pagamento in ('pix', 'dinheiro', 'cartao', 'outro'));

-- Telefone passa a ser opcional apenas em atendimentos lançados pelo barbeiro
alter table public.agendamentos alter column cliente_tel drop not null;
alter table public.agendamentos drop constraint if exists agendamentos_cliente_tel_check;
alter table public.agendamentos add constraint agendamentos_cliente_tel_check
  check (case when cliente_tel is null then origem = 'barbeiro' or status in ('concluido', 'faltou', 'cancelado')
              else cliente_tel ~ '^55[1-9][0-9][0-9]{8,9}$' end);

create index if not exists agendamentos_status_inicio_idx on public.agendamentos (status, inicio);

-- ---------------------------------------------------------------------
-- 2. GATILHO ATUALIZADO: preço, fim, bloqueio e dados do fechamento
-- ---------------------------------------------------------------------
create or replace function public.tg_agendamento_antes() returns trigger
language plpgsql security definer set search_path = '' as $$
declare dur int; preco int; recalcular boolean; trocou_servico boolean;
begin
  if tg_op = 'INSERT' then
    recalcular := true; trocou_servico := true;
  else
    trocou_servico := new.servico_id is distinct from old.servico_id;
    recalcular := trocou_servico or new.inicio is distinct from old.inicio;
  end if;

  if new.cliente_tel is not null then
    new.cliente_tel := nullif(public.normalizar_tel(new.cliente_tel), '');
  end if;

  if recalcular then
    select duracao_min, preco_centavos into dur, preco from public.servicos where id = new.servico_id;
    new.fim := new.inicio + make_interval(mins => dur);
    if trocou_servico then new.preco_centavos := preco; end if;
    if new.status <> 'cancelado' and exists (
         select 1 from public.bloqueios b
          where tstzrange(b.inicio, b.fim, '[)') && tstzrange(new.inicio, new.fim, '[)')) then
      raise exception 'HORARIO_BLOQUEADO';
    end if;
  end if;

  -- Fechamento: sem valor informado, vale o preço de tabela
  if new.status = 'concluido' then
    new.valor_cobrado_centavos := coalesce(new.valor_cobrado_centavos, new.preco_centavos);
    new.concluido_em := coalesce(new.concluido_em, now());
  else
    new.valor_cobrado_centavos := null;
    new.forma_pagamento := null;
    new.concluido_em := null;
  end if;
  return new;
end $$;

-- Quando mandar o lembrete: X horas antes, mas nunca antes das 8h nem depois das 20h.
-- Corte às 9h → lembrete às 20h da véspera. Se já passou, tenta às 8h do dia; senão, não manda.
create or replace function public.horario_lembrete(p_inicio timestamptz) returns timestamptz
language plpgsql stable security definer set search_path = '' as $$
declare c public.config; v timestamptz; local_v timestamp; dia_inicio date;
begin
  select * into c from public.config where id = 1;
  v := p_inicio - make_interval(hours => c.lembrete_horas);
  local_v := v at time zone c.fuso;
  dia_inicio := (p_inicio at time zone c.fuso)::date;
  if local_v::time < time '08:00' then
    v := ((dia_inicio - 1) + time '20:00') at time zone c.fuso;
  elsif local_v::time > time '20:00' then
    v := (local_v::date + time '20:00') at time zone c.fuso;
  end if;
  if v < now() + interval '10 minutes' then
    v := (dia_inicio + time '08:00') at time zone c.fuso;
    if v < now() + interval '10 minutes' or v > p_inicio - interval '30 minutes' then
      return null;
    end if;
  end if;
  return v;
end $$;
revoke execute on function public.horario_lembrete(timestamptz) from public, anon, authenticated;

-- Mensagens: atendimento sem telefone não gera mensagens
create or replace function public.tg_agendamento_mensagens() returns trigger
language plpgsql security definer set search_path = '' as $$
declare c public.config;
begin
  select * into c from public.config where id = 1;

  if tg_op = 'INSERT' then
    if new.status in ('marcado', 'confirmado') then
      if new.aceita_whatsapp and new.cliente_tel is not null then
        insert into public.mensagens (agendamento_id, tipo, destino)
        values (new.id, 'confirmacao', new.cliente_tel);
        if public.horario_lembrete(new.inicio) is not null then
          insert into public.mensagens (agendamento_id, tipo, destino, enviar_em)
          values (new.id, 'lembrete', new.cliente_tel, public.horario_lembrete(new.inicio));
        end if;
      end if;
      if new.origem = 'site' then
        insert into public.mensagens (agendamento_id, tipo, destino)
        values (new.id, 'aviso_barbeiro', c.whatsapp_barbeiro);
      end if;
    end if;

  elsif tg_op = 'UPDATE' then
    if new.status in ('cancelado', 'faltou', 'concluido') and old.status in ('marcado', 'confirmado') then
      update public.mensagens set status = 'cancelada'
       where agendamento_id = new.id and status = 'pendente' and tipo = 'lembrete';
    end if;
    if new.status = 'cancelado' and old.status <> 'cancelado' then
      update public.mensagens set status = 'cancelada'
       where agendamento_id = new.id and status = 'pendente';
      if new.cancelado_por = 'cliente' then
        insert into public.mensagens (agendamento_id, tipo, destino)
        values (new.id, 'cancelamento', c.whatsapp_barbeiro);
      end if;
    elsif new.inicio is distinct from old.inicio then
      update public.mensagens
         set enviar_em = coalesce(public.horario_lembrete(new.inicio), enviar_em),
             status = case when public.horario_lembrete(new.inicio) is null then 'cancelada' else status end
       where agendamento_id = new.id and tipo = 'lembrete' and status = 'pendente';
    end if;
  end if;
  return null;
end $$;

-- =====================================================================
-- 3. RELATÓRIOS (só o barbeiro; todos conferem is_admin)
-- =====================================================================

-- Panorama de um período, com comparação ao período anterior de mesmo tamanho
create or replace function public.relatorio(p_ini date, p_fim date) returns json
language plpgsql stable security definer set search_path = '' as $$
declare
  c public.config; v_ini timestamptz; v_fim timestamptz; a_ini timestamptz;
  dias int; disp numeric; bloq numeric; r json;
begin
  if not public.is_admin() then raise exception 'SEM_PERMISSAO'; end if;
  if p_ini is null or p_fim is null or p_fim < p_ini or p_fim - p_ini > 366 then
    raise exception 'PERIODO_INVALIDO';
  end if;
  select * into c from public.config where id = 1;
  dias  := p_fim - p_ini + 1;
  v_ini := p_ini::timestamp at time zone c.fuso;
  v_fim := (p_fim + 1)::timestamp at time zone c.fuso;
  a_ini := (p_ini - dias)::timestamp at time zone c.fuso;

  -- Minutos em que a agenda esteve aberta (equipe e datas especiais: melhorias.sql)
  disp := public.minutos_disponiveis(p_ini, p_fim);

  select coalesce(sum(greatest(0, extract(epoch from (
           least(b.fim, ((b.inicio at time zone c.fuso)::date + c.fecha) at time zone c.fuso)
         - greatest(b.inicio, ((b.inicio at time zone c.fuso)::date + c.abre) at time zone c.fuso))) / 60)), 0)
    into bloq
    from public.bloqueios b where b.inicio >= v_ini and b.inicio < v_fim;

  with base as (
    select a.*, s.nome as servico,
           extract(epoch from (a.fim - a.inicio)) / 60 as dur,
           a.inicio at time zone c.fuso as local
      from public.agendamentos a join public.servicos s on s.id = a.servico_id
     where a.inicio >= v_ini and a.inicio < v_fim
  ), conc as (select * from base where status = 'concluido')
  select json_build_object(
    'periodo',            json_build_object('ini', p_ini, 'fim', p_fim, 'dias', dias),
    'atendimentos',       (select count(*) from conc),
    'receita',            (select coalesce(sum(valor_cobrado_centavos), 0) from conc),
    'valor_tabela',       (select coalesce(sum(preco_centavos), 0) from conc),
    'descontos',          (select coalesce(sum(greatest(preco_centavos - valor_cobrado_centavos, 0)), 0) from conc),
    'qtd_com_desconto',   (select count(*) from conc where valor_cobrado_centavos < preco_centavos),
    'acrescimos',         (select coalesce(sum(greatest(valor_cobrado_centavos - preco_centavos, 0)), 0) from conc),
    'faltas',             (select count(*) from base where status = 'faltou'),
    'valor_faltas',       (select coalesce(sum(preco_centavos), 0) from base where status = 'faltou'),
    'cancelados_cliente', (select count(*) from base where status = 'cancelado' and cancelado_por = 'cliente'),
    'cancelados_barbeiro',(select count(*) from base where status = 'cancelado' and coalesce(cancelado_por, 'barbeiro') = 'barbeiro'),
    'sem_fechamento',     (select count(*) from base where status in ('marcado', 'confirmado') and inicio < now()),
    'agendados_futuros',  (select count(*) from base where status in ('marcado', 'confirmado') and inicio >= now()),
    'previsto_futuro',    (select coalesce(sum(preco_centavos), 0) from base where status in ('marcado', 'confirmado') and inicio >= now()),
    'minutos_atendidos',  (select coalesce(round(sum(dur)), 0) from conc),
    'minutos_disponiveis',greatest(round(disp - bloq), 0),
    'clientes_atendidos', (select count(distinct cliente_tel) from conc where cliente_tel is not null),
    'clientes_novos',     (select count(distinct t.cliente_tel) from conc t
                            where t.cliente_tel is not null and not exists (
                              select 1 from public.agendamentos o
                               where o.cliente_tel = t.cliente_tel and o.status = 'concluido' and o.inicio < v_ini)),
    'avulsos',            (select count(*) from conc where cliente_tel is null),
    'origem_site',        (select count(*) from base where origem = 'site' and status <> 'cancelado'),
    'origem_manual',      (select count(*) from base where origem = 'barbeiro' and status <> 'cancelado'),
    'por_servico',        (select coalesce(json_agg(x order by x.receita desc), '[]'::json) from (
                             select servico, count(*) as qtd, sum(valor_cobrado_centavos) as receita
                               from conc group by servico) x),
    'por_dia_semana',     (select coalesce(json_agg(x order by x.dow), '[]'::json) from (
                             select extract(dow from local)::int as dow, count(*) as qtd,
                                    sum(valor_cobrado_centavos) as receita
                               from conc group by 1) x),
    'por_hora',           (select coalesce(json_agg(x order by x.hora), '[]'::json) from (
                             select extract(hour from local)::int as hora, count(*) as qtd
                               from base where status <> 'cancelado' group by 1) x),
    'por_pagamento',      (select coalesce(json_agg(x order by x.receita desc), '[]'::json) from (
                             select coalesce(forma_pagamento, 'nao_informado') as forma, count(*) as qtd,
                                    sum(valor_cobrado_centavos) as receita
                               from conc group by 1) x),
    'ranking',            (select coalesce(json_agg(x order by x.gasto desc), '[]'::json) from (
                             select cliente_tel as tel,
                                    (array_agg(cliente_nome order by inicio desc))[1] as nome,
                                    count(*) as visitas, sum(valor_cobrado_centavos) as gasto, max(inicio) as ultima
                               from conc where cliente_tel is not null
                              group by cliente_tel order by sum(valor_cobrado_centavos) desc limit 15) x),
    'anterior',           (select json_build_object(
                               'atendimentos', count(*) filter (where status = 'concluido'),
                               'receita', coalesce(sum(valor_cobrado_centavos) filter (where status = 'concluido'), 0),
                               'faltas', count(*) filter (where status = 'faltou'))
                             from public.agendamentos where inicio >= a_ini and inicio < v_ini)
  ) into r;
  return r;
end $$;

-- Ficha de um cliente (o telefone identifica a pessoa; os nomes podem variar)
create or replace function public.cliente_detalhe(p_tel text, p_ini date, p_fim date) returns json
language plpgsql stable security definer set search_path = '' as $$
declare c public.config; v_tel text; v_ini timestamptz; v_fim timestamptz; r json;
begin
  if not public.is_admin() then raise exception 'SEM_PERMISSAO'; end if;
  select * into c from public.config where id = 1;
  v_tel := public.normalizar_tel(p_tel);
  v_ini := coalesce(p_ini, '2000-01-01')::timestamp at time zone c.fuso;
  v_fim := (coalesce(p_fim, '2100-01-01') + 1)::timestamp at time zone c.fuso;

  select json_build_object(
    'tel', v_tel,
    'nome', (select cliente_nome from public.agendamentos where cliente_tel = v_tel order by inicio desc limit 1),
    'nomes', (select coalesce(json_agg(distinct cliente_nome), '[]'::json) from public.agendamentos where cliente_tel = v_tel),
    'periodo', (select json_build_object(
                  'visitas', count(*) filter (where status = 'concluido'),
                  'gasto', coalesce(sum(valor_cobrado_centavos) filter (where status = 'concluido'), 0),
                  'descontos', coalesce(sum(greatest(preco_centavos - valor_cobrado_centavos, 0)) filter (where status = 'concluido'), 0),
                  'faltas', count(*) filter (where status = 'faltou'),
                  'cancelamentos', count(*) filter (where status = 'cancelado'))
                from public.agendamentos where cliente_tel = v_tel and inicio >= v_ini and inicio < v_fim),
    'geral', (select json_build_object(
                'visitas', count(*), 'gasto', coalesce(sum(valor_cobrado_centavos), 0),
                'primeira', min(inicio), 'ultima', max(inicio),
                'intervalo_medio_dias', case when count(*) > 1 then
                    round(extract(epoch from (max(inicio) - min(inicio))) / 86400 / (count(*) - 1)) end)
              from public.agendamentos where cliente_tel = v_tel and status = 'concluido'),
    'faltas_total', (select count(*) from public.agendamentos where cliente_tel = v_tel and status = 'faltou'),
    'proximo', (select json_build_object('inicio', a.inicio, 'servico', s.nome)
                  from public.agendamentos a join public.servicos s on s.id = a.servico_id
                 where a.cliente_tel = v_tel and a.status in ('marcado', 'confirmado') and a.inicio >= now()
                 order by a.inicio limit 1),
    'servico_preferido', (select s.nome from public.agendamentos a join public.servicos s on s.id = a.servico_id
                           where a.cliente_tel = v_tel and a.status = 'concluido'
                           group by s.nome order by count(*) desc limit 1),
    'historico', (select coalesce(json_agg(x order by x.inicio desc), '[]'::json) from (
                    select a.inicio, s.nome as servico, a.status, a.preco_centavos,
                           a.valor_cobrado_centavos, a.forma_pagamento
                      from public.agendamentos a join public.servicos s on s.id = a.servico_id
                     where a.cliente_tel = v_tel order by a.inicio desc limit 60) x)
  ) into r;
  return r;
end $$;

-- Busca geral de clientes por nome ou telefone (vazio = todos)
create or replace function public.buscar_clientes(p_busca text, p_ordem text default 'gasto') returns json
language plpgsql stable security definer set search_path = '' as $$
declare v_txt text; v_dig text; r json;
begin
  if not public.is_admin() then raise exception 'SEM_PERMISSAO'; end if;
  v_txt := btrim(coalesce(p_busca, ''));
  v_dig := regexp_replace(v_txt, '\D', '', 'g');
  select coalesce(json_agg(x), '[]'::json) into r from (
    select a.cliente_tel as tel,
           (array_agg(a.cliente_nome order by a.inicio desc))[1] as nome,
           count(*) filter (where a.status = 'concluido') as visitas,
           coalesce(sum(a.valor_cobrado_centavos) filter (where a.status = 'concluido'), 0) as gasto,
           max(a.inicio) filter (where a.status = 'concluido') as ultima,
           count(*) filter (where a.status = 'faltou') as faltas
      from public.agendamentos a
     where a.cliente_tel is not null
       and (v_txt = ''
            or (length(v_dig) >= 4 and a.cliente_tel like '%' || v_dig || '%')
            or (length(v_txt) >= 2 and a.cliente_nome ilike '%' || v_txt || '%'))
     group by a.cliente_tel
     order by case when p_ordem = 'visitas' then count(*) filter (where a.status = 'concluido') end desc nulls last,
              case when p_ordem = 'recente' then max(a.inicio) end desc nulls last,
              coalesce(sum(a.valor_cobrado_centavos) filter (where a.status = 'concluido'), 0) desc
     limit 50) x;
  return r;
end $$;

-- Clientes que costumavam vir e sumiram (bons para um convite de volta)
create or replace function public.clientes_sumidos() returns json
language plpgsql stable security definer set search_path = '' as $$
declare r json;
begin
  if not public.is_admin() then raise exception 'SEM_PERMISSAO'; end if;
  select coalesce(json_agg(x), '[]'::json) into r from (
    select y.* from (
      select a.cliente_tel as tel,
             (array_agg(a.cliente_nome order by a.inicio desc))[1] as nome,
             count(*) as visitas, sum(a.valor_cobrado_centavos) as gasto, max(a.inicio) as ultima,
             round(extract(epoch from (max(a.inicio) - min(a.inicio))) / 86400 / (count(*) - 1))::int as intervalo,
             floor(extract(epoch from (now() - max(a.inicio))) / 86400)::int as dias_sem_vir
        from public.agendamentos a
       where a.status = 'concluido' and a.cliente_tel is not null
       group by a.cliente_tel having count(*) >= 2) y
     where y.dias_sem_vir > greatest(y.intervalo * 1.5, 21)
       and not exists (select 1 from public.agendamentos f
                        where f.cliente_tel = y.tel and f.status in ('marcado', 'confirmado') and f.inicio >= now())
     order by y.gasto desc
     limit 30) x;
  return r;
end $$;

revoke execute on function public.relatorio(date, date)             from public, anon;
revoke execute on function public.cliente_detalhe(text, date, date) from public, anon;
revoke execute on function public.buscar_clientes(text, text)       from public, anon;
revoke execute on function public.clientes_sumidos()                from public, anon;
grant execute on function public.relatorio(date, date)             to authenticated;
grant execute on function public.cliente_detalhe(text, date, date) to authenticated;
grant execute on function public.buscar_clientes(text, text)       to authenticated;
grant execute on function public.clientes_sumidos()                to authenticated;

-- =====================================================================
-- 4. EXCLUSÃO DE DADOS A PEDIDO DO CLIENTE (LGPD)
-- Cancela horários futuros e apaga nome e telefone do histórico.
-- Os valores continuam nos relatórios, sem identificar a pessoa.
-- =====================================================================
create or replace function public.excluir_dados_cliente(p_tel text) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare v_tel text; v_qtd int;
begin
  if not public.is_admin() then raise exception 'SEM_PERMISSAO'; end if;
  v_tel := public.normalizar_tel(p_tel);
  update public.agendamentos set status = 'cancelado', cancelado_por = 'barbeiro'
   where cliente_tel = v_tel and status in ('marcado', 'confirmado');
  update public.mensagens set status = 'cancelada'
   where status = 'pendente' and agendamento_id in (select id from public.agendamentos where cliente_tel = v_tel);
  update public.mensagens set destino = 'removido'
   where agendamento_id in (select id from public.agendamentos where cliente_tel = v_tel);
  update public.agendamentos set cliente_nome = 'Cliente removido', cliente_tel = null
   where cliente_tel = v_tel;
  get diagnostics v_qtd = row_count;
  return json_build_object('registros', v_qtd);
end $$;
revoke execute on function public.excluir_dados_cliente(text) from public, anon;
grant execute on function public.excluir_dados_cliente(text) to authenticated;
