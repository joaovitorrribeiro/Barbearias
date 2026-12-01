\set QUIET on
create or replace function public.t(nome text, papel text, comando text, espera text, usuario text default null)
returns void language plpgsql as $$
declare res text; erro text; ok boolean;
begin
  perform set_config('request.jwt.claim.sub', coalesce(usuario, ''), true);
  execute format('set local role %I', papel);
  begin execute comando into res; exception when others then erro := sqlerrm; end;
  reset role;
  ok := case when espera = 'erro' then erro is not null when espera = 'ok' then erro is null
             else erro is null and coalesce(res, '(null)') = substr(espera, 2) end;
  raise notice '% % → %', case when ok then 'PASSOU' else 'FALHOU' end, nome, left(coalesce('ERRO: ' || erro, coalesce(res, '(null)')), 120);
end $$;
insert into auth.users(id) values ('11111111-1111-1111-1111-111111111111');
insert into admins values ('11111111-1111-1111-1111-111111111111');
select (current_date + ((9 - extract(dow from current_date)::int) % 7 + 7)) as terca \gset
\echo ===== CORREÇÕES =====
select t('telefone 037 aceito', 'anon', format($q$select criar_agendamento(1, %L, '09:00', 'Zero Frente', '037 98888-0004')->>'servico'$q$, :'terca'), '=Corte');
select t('telefone gravado sem o zero', 'postgres', $q$select cliente_tel from agendamentos where cliente_nome='Zero Frente'$q$, '=5537988880004');
select t('nome com caracteres invisíveis é limpo', 'anon', format($q$select criar_agendamento(1, %L, '09:30', E'Jo​ão‮ Silva', '37988880005')->>'servico'$q$, :'terca'), '=Corte');
select t('nome gravado limpo', 'postgres', $q$select cliente_nome from agendamentos where cliente_tel='5537988880005'$q$, '=João Silva');
\echo ----- robô vindo do mesmo endereço -----
do $$
declare dia date := current_date + ((9 - extract(dow from current_date)::int) % 7 + 7); n int := 0; h record;
begin
  perform set_config('request.headers', '{"x-forwarded-for": "200.1.2.3, 10.0.0.1"}', true);
  set local role anon;
  for i in 1..20 loop
    begin
      select hora into h from horarios_livres(2, dia + 2) limit 1;
      perform criar_agendamento(2, dia + 2, h.hora, 'Robo ' || i, '3795' || lpad(i::text, 7, '0'));
      n := n + 1;
    exception when others then raise notice 'parou no %º: %', i, sqlerrm; exit;
    end;
  end loop;
  reset role;
  raise notice '% aceitos do mesmo endereço (limite esperado: 8)', n;
end $$;
select t('outro endereço continua agendando', 'anon', format($q$select (set_config('request.headers', '{"x-forwarded-for": "177.9.9.9"}', true) is not null and criar_agendamento(2, %L::date + 3, '10:00', 'Cliente Real', '37988880099') is not null)::text$q$, :'terca'), '=true');
select t('IP não fica gravado em texto', 'postgres', $q$select (count(*) filter (where ip_hash like '%200.1%') = 0 and count(*) > 0)::text from tentativas_agendamento$q$, '=true');
select t('visitante não lê tentativas', 'anon', 'select count(*)::text from tentativas_agendamento', 'erro');
\echo ----- lembretes em horário decente -----
insert into agendamentos(servico_id,cliente_nome,cliente_tel,inicio,origem) values
  (2,'Cedo','37991110004', (:'terca'::date + 4 + time '09:00') at time zone 'America/Sao_Paulo','barbeiro'),
  (2,'Tarde','37991110005', (:'terca'::date + 4 + time '15:00') at time zone 'America/Sao_Paulo','barbeiro'),
  (2,'Meio','37991110006', (:'terca'::date + 4 + time '10:30') at time zone 'America/Sao_Paulo','barbeiro');
select t('corte 9h → lembrete 20h da véspera', 'postgres', $q$select to_char(m.enviar_em at time zone 'America/Sao_Paulo', 'HH24:MI') || (case when (m.enviar_em at time zone 'America/Sao_Paulo')::date < (a.inicio at time zone 'America/Sao_Paulo')::date then ' véspera' else ' mesmo dia' end) from mensagens m join agendamentos a on a.id=m.agendamento_id where a.cliente_nome='Cedo' and m.tipo='lembrete'$q$, '=20:00 véspera');
select t('corte 15h → lembrete 12h', 'postgres', $q$select to_char(m.enviar_em at time zone 'America/Sao_Paulo', 'HH24:MI') from mensagens m join agendamentos a on a.id=m.agendamento_id where a.cliente_nome='Tarde' and m.tipo='lembrete'$q$, '=12:00');
select t('corte 10:30 → lembrete 20h da véspera (7:30 é cedo)', 'postgres', $q$select to_char(m.enviar_em at time zone 'America/Sao_Paulo', 'HH24:MI') from mensagens m join agendamentos a on a.id=m.agendamento_id where a.cliente_nome='Meio' and m.tipo='lembrete'$q$, '=20:00');
\echo ----- exclusão de dados (LGPD) -----
insert into agendamentos(servico_id,cliente_nome,cliente_tel,inicio,origem,status) values
  (1,'Maria Apagar','37977770001', now() - interval '20 days','site','concluido'),
  (1,'Maria A.','37977770001', now() + interval '5 days','site','marcado');
select t('visitante não pode excluir', 'anon', $q$select excluir_dados_cliente('37977770001')::text$q$, 'erro');
select t('barbeiro exclui dados da cliente', 'authenticated', $q$select excluir_dados_cliente('(37) 97777-0001')->>'registros'$q$, '=2', '11111111-1111-1111-1111-111111111111');
select t('nome e telefone apagados', 'postgres', $q$select count(*)::text from agendamentos where cliente_nome like 'Maria%' or cliente_tel='5537977770001'$q$, '=0');
select t('horário futuro dela foi cancelado', 'postgres', $q$select string_agg(status::text, ',' order by inicio) from agendamentos where cliente_nome='Cliente removido'$q$, '=concluido,cancelado');
select t('valor continua no faturamento', 'authenticated', $q$select ((relatorio(current_date - 30, current_date)->>'receita')::int >= 6000)::text$q$, '=true', '11111111-1111-1111-1111-111111111111');
select t('agendamento novo pelo site sem telefone segue proibido', 'postgres', $q$with x as (insert into agendamentos(servico_id,cliente_nome,cliente_tel,inicio,origem) values (1,'Xavier',null, now()+interval '9 days','site') returning 1) select count(*)::text from x$q$, 'erro');
\set QUIET on
select (current_date + ((9 - extract(dow from current_date)::int) % 7 + 7) + 4) as dia \gset
delete from agendamentos where cliente_nome = 'Cedo';
insert into agendamentos(servico_id,cliente_nome,cliente_tel,inicio,origem) values (2,'Cedo','37991110004', (:'dia'::date + time '09:00') at time zone 'America/Sao_Paulo','barbeiro');
select 'às 9h → lembrete ' || to_char(m.enviar_em at time zone 'America/Sao_Paulo', 'DD HH24:MI') from mensagens m where m.tipo='lembrete';
update agendamentos set inicio = (:'dia'::date + time '17:00') at time zone 'America/Sao_Paulo' where cliente_nome='Cedo';
select 'movido para 17h → lembrete ' || to_char(m.enviar_em at time zone 'America/Sao_Paulo', 'DD HH24:MI') from mensagens m where m.tipo='lembrete';
