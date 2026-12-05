-- =====================================================================
-- TESTES DA AUDITORIA (23/11): permissões explícitas, limites por conexão,
-- capacidade da agenda com equipe/datas especiais e robôs.
-- =====================================================================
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
insert into auth.users(id) values ('11111111-1111-1111-1111-111111111111'), ('22222222-2222-2222-2222-222222222222');
insert into admins values ('11111111-1111-1111-1111-111111111111');
\set ADM '11111111-1111-1111-1111-111111111111'
\set OUTRO '22222222-2222-2222-2222-222222222222'
select (current_date + ((9 - extract(dow from current_date)::int) % 7 + 7)) as terca \gset

\echo ----- o barbeiro continua fazendo tudo com as permissões explícitas -----
select t('lê agendamentos', 'authenticated', 'select count(*)::text from agendamentos', '=0', :'ADM');
select t('cria serviço (usa a sequência)', 'authenticated', $q$with x as (insert into servicos(nome,duracao_min,preco_centavos) values ('Pigmentação',30,4000) returning 1) select count(*)::text from x$q$, '=1', :'ADM');
select t('cria profissional', 'authenticated', $q$with x as (insert into profissionais(nome) values ('Lucas') returning 1) select count(*)::text from x$q$, '=1', :'ADM');
select t('muda o funcionamento', 'authenticated', $q$with x as (update config set endereco='Rua A, 10' returning 1) select count(*)::text from x$q$, '=1', :'ADM');
select t('lança atendimento avulso', 'authenticated', format($q$with x as (insert into agendamentos(servico_id,cliente_nome,inicio,origem,status) values (1,'Avulso',%L::date + time '11:00','barbeiro','concluido') returning 1) select count(*)::text from x$q$, :'terca'), '=1', :'ADM');
select t('bloqueia horário', 'authenticated', format($q$with x as (insert into bloqueios(inicio,fim,motivo) values (%L::date + time '15:00', %L::date + time '16:00','médico') returning 1) select count(*)::text from x$q$, :'terca', :'terca'), '=1', :'ADM');
select t('abre data especial', 'authenticated', $q$with x as (insert into datas_especiais(dia,abre,fecha) values (current_date + 40,'09:00','13:00') returning 1) select count(*)::text from x$q$, '=1', :'ADM');
select t('lê as mensagens', 'authenticated', 'select (count(*) >= 0)::text from mensagens', '=true', :'ADM');
select t('não mexe nos códigos', 'authenticated', 'select count(*)::text from codigos_verificacao', 'erro', :'ADM');
select t('não mexe nas tentativas', 'authenticated', 'select count(*)::text from tentativas_agendamento', 'erro', :'ADM');
select t('usuário que não é barbeiro não vê agenda', 'authenticated', 'select count(*)::text from agendamentos', '=0', :'OUTRO');
select t('usuário que não é barbeiro não muda preço', 'authenticated', $q$with x as (update servicos set preco_centavos=1 returning 1) select count(*)::text from x$q$, '=0', :'OUTRO');
update profissionais set ativo = false where nome = 'Lucas';
delete from datas_especiais;

\echo ----- capacidade da agenda (Agenda ocupada) -----
-- 1 profissional, terça normal: 9h-19h menos 1h de almoço = 540 min
select t('1 profissional, dia normal', 'postgres', format('select minutos_disponiveis(%L, %L)::int::text', :'terca', :'terca'), '=540');
update profissionais set ativo = true where nome = 'Lucas';
select t('2 profissionais: o dobro', 'postgres', format('select minutos_disponiveis(%L, %L)::int::text', :'terca', :'terca'), '=1080');
update profissionais set dias_semana = '{3,4,5,6}' where nome = 'Lucas';
select t('Lucas não trabalha terça: só um', 'postgres', format('select minutos_disponiveis(%L, %L)::int::text', :'terca', :'terca'), '=540');
insert into datas_especiais(dia, abre, fecha) values (:'terca'::date - 1, '09:00', '13:00');
select t('segunda com data especial: 4h por profissional', 'postgres', format('select minutos_disponiveis(%L, %L)::int::text', :'terca'::date - 1, :'terca'::date - 1), '=480');
select t('domingo fechado: zero', 'postgres', format('select minutos_disponiveis(%L, %L)::int::text', :'terca'::date - 2, :'terca'::date - 2), '=0');
select t('relatório usa a nova capacidade', 'authenticated', format($q$select (relatorio(%L, %L)->>'minutos_disponiveis')$q$, :'terca'::date - 2, :'terca'), '=960', :'ADM');  -- 0 + 480 + 540 − 60 do bloqueio
update profissionais set ativo = false where nome = 'Lucas';
delete from datas_especiais;
delete from bloqueios;

\echo ----- limite por conexão: agendamento e fila de espera -----
do $$
declare dia date := current_date + ((9 - extract(dow from current_date)::int) % 7 + 7); n int := 0; h record;
begin
  perform set_config('request.headers', '{"cf-connecting-ip": "189.40.1.1"}', true);
  set local role anon;
  for i in 1..15 loop
    begin
      select hora into h from horarios_livres(2, dia + 3) limit 1;
      perform criar_agendamento(2, dia + 3, h.hora, 'Cliente ' || i, '3796' || lpad(i::text, 7, '0'));
      n := n + 1;
    exception when others then exit;
    end;
  end loop;
  reset role;
  raise notice '% % agendamentos aceitos do mesmo endereço (esperado 8: folga para operadora de celular)', case when n = 8 then 'PASSOU' else 'FALHOU' end, n;
end $$;
do $$
declare dia date := current_date + ((9 - extract(dow from current_date)::int) % 7 + 7); n int := 0;
begin
  perform set_config('request.headers', '{"cf-connecting-ip": "189.50.2.2"}', true);
  set local role anon;
  for i in 1..15 loop
    begin
      perform entrar_lista_espera(1, dia + 4, 'Fila ' || i, '3797' || lpad(i::text, 7, '0'));
      n := n + 1;
    exception when others then exit;
    end;
  end loop;
  reset role;
  raise notice '% % entradas na fila do mesmo endereço (esperado 8)', case when n = 8 then 'PASSOU' else 'FALHOU' end, n;
end $$;
select t('outro endereço entra na fila', 'anon', format($q$select (set_config('request.headers', '{"cf-connecting-ip": "177.1.1.1"}', true) is not null and (entrar_lista_espera(1, %L::date + 4, 'Ana Real', '37988887777')->>'ok')::boolean)::text$q$, :'terca'), '=true');

\echo ----- robôs (service_role) -----
select token as tok from agendamentos where cliente_tel = '5537960000001' \gset
select t('robô cancela pelo token (regra de prazo)', 'service_role', format($q$select (cancelar_agendamento(%L)->>'ok')$q$, :'tok'), '=true');
select t('robô atualiza a fila de mensagens', 'service_role', $q$with x as (update mensagens set erro = erro where id = (select min(id) from mensagens) returning 1) select count(*)::text from x$q$, '=1');
select t('robô sai dos convites', 'service_role', format($q$select (sair_dos_convites(%L)->>'ok')$q$, :'tok'), '=true');
