-- =====================================================================
-- TESTES DO RECONHECIMENTO DO CLIENTE PELO CELULAR (cliente-pelo-celular.sql)
-- Só o servidor do site consulta; devolve nome mascarado; limite por IP.
-- =====================================================================
\set QUIET on
create or replace function public.t(nome text, papel text, comando text, espera text, usuario text default null, cab text default null)
returns void language plpgsql as $$
declare res text; erro text; ok boolean;
begin
  perform set_config('request.jwt.claim.sub', coalesce(usuario, ''), true);
  perform set_config('request.headers', coalesce(cab, '{}'), true);
  execute format('set local role %I', papel);
  begin execute comando into res; exception when others then erro := sqlerrm; end;
  reset role;
  ok := case when espera = 'erro' then erro is not null when espera = 'ok' then erro is null
             when espera like 'erro:%' then erro like '%' || substr(espera, 6) || '%'
             else erro is null and coalesce(res, '(null)') = substr(espera, 2) end;
  raise notice '% % → %', case when ok then 'PASSOU' else 'FALHOU' end, nome, left(coalesce('ERRO: ' || erro, coalesce(res, '(null)')), 120);
end $$;
insert into auth.users(id) values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;
insert into admins values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;
\set ADM '11111111-1111-1111-1111-111111111111'
select ((now() at time zone 'America/Sao_Paulo')::date + ((9 - extract(dow from (now() at time zone 'America/Sao_Paulo'))::int) % 7 + 7)) as terca \gset
select (:'terca'::date + 1) as quarta \gset


\echo ===== QUEM PODE CONSULTAR =====
select t('visitante não chama a consulta pela chave pública', 'anon', $q$select cliente_pelo_tel_verificado('37900000011', '1.2.3.4')::text$q$, 'erro:permission denied');
select t('barbeiro logado também não chama a consulta', 'authenticated', $q$select cliente_pelo_tel_verificado('37900000011', '1.2.3.4')::text$q$, 'erro:permission denied', :'ADM');
select t('visitante não chama nome_mascarado', 'anon', $q$select nome_mascarado('Ana')$q$, 'erro:permission denied');
select t('visitante não lê o registro de consultas', 'anon', $q$select count(*)::text from consultas_cliente$q$, 'erro:permission denied');
select t('visitante não grava no registro de consultas', 'anon', $q$insert into consultas_cliente (ip_hash) values ('x') returning 'gravou'$q$, 'erro:permission denied');
select t('barbeiro não mexe no registro de consultas', 'authenticated', $q$delete from consultas_cliente returning 'apagou'$q$, 'erro:permission denied', :'ADM');

\echo ===== RESPOSTAS =====
select t('número novo: não conhecido', 'service_role', $q$select (cliente_pelo_tel_verificado('37900000011', '1.2.3.4')->>'conhecido')$q$, '=false');
select t('número novo: sem nome', 'service_role', $q$select coalesce(cliente_pelo_tel_verificado('37900000011', '1.2.3.4')->>'apelido', 'vazio')$q$, '=vazio');
select t('telefone inválido é recusado', 'service_role', $q$select cliente_pelo_tel_verificado('123', '1.2.3.4')::text$q$, 'erro:TELEFONE_INVALIDO');
select t('IP vazio é recusado', 'service_role', $q$select cliente_pelo_tel_verificado('37900000011', ' ')::text$q$, 'erro:IP_INVALIDO');
select t('cliente agenda pela 1ª vez', 'anon', format($q$select criar_agendamento(1, %L, '09:00', 'João Carlos da Silva', '(37) 9 0000-0012')->>'servico'$q$, :'terca'), '=Corte');
select t('na volta: conhecido', 'service_role', $q$select (cliente_pelo_tel_verificado('37900000012', '1.2.3.5')->>'conhecido')$q$, '=true');
select t('na volta: apelido = primeiro nome + inicial do último', 'service_role', $q$select cliente_pelo_tel_verificado('37900000012', '1.2.3.5')->>'apelido'$q$, '=João S.');
select t('na volta: nome completo fica para o servidor gravar', 'service_role', $q$select cliente_pelo_tel_verificado('37900000012', '1.2.3.5')->>'nome'$q$, '=João Carlos da Silva');
select t('telefone digitado de outro jeito (com +55 e máscara) acha o mesmo cliente', 'service_role', $q$select cliente_pelo_tel_verificado('+55 (37) 9 0000-0012', '1.2.3.5')->>'apelido'$q$, '=João S.');
select t('vale o nome mais recente (fila de espera)', 'anon', format($q$select entrar_lista_espera(1, %L, 'Joãozinho', '37900000012')->>'ok'$q$, :'quarta'), '=true');
select t('apelido de nome com uma palavra só', 'service_role', $q$select cliente_pelo_tel_verificado('37900000012', '1.2.3.5')->>'apelido'$q$, '=Joãozinho');
select t('apelido em minúsculas: inicial maiúscula', 'service_role', $q$select nome_mascarado('ana paula souza')$q$, '=ana S.');
select t('cliente apagado (LGPD) deixa de ser reconhecido', 'authenticated', $q$select (excluir_dados_cliente('37900000012') is not null)::text$q$, '=true', :'ADM');
select t('depois de apagado: não conhecido', 'service_role', $q$select (cliente_pelo_tel_verificado('37900000012', '1.2.3.5')->>'conhecido')$q$, '=false');

\echo ===== LIMITE DE CONSULTAS =====
delete from consultas_cliente;
do $$ declare i int; begin
  for i in 1..10 loop perform public.cliente_pelo_tel_verificado('379000001' || lpad(i::text, 2, '0'), '9.9.9.9'); end loop; end $$;
select t('11ª consulta na mesma hora pelo mesmo IP é recusada', 'service_role', $q$select cliente_pelo_tel_verificado('37900000199', '9.9.9.9')::text$q$, 'erro:MUITAS_TENTATIVAS');
select t('outro IP continua consultando', 'service_role', $q$select (cliente_pelo_tel_verificado('37900000199', '9.9.9.8')->>'conhecido')$q$, '=false');
select t('o servidor buscando o nome para gravar não conta no limite', 'service_role', $q$select (cliente_pelo_tel_verificado('37900000199', '9.9.9.9', false)->>'conhecido')$q$, '=false');
select t('IP guardado só como resumo (hash), nunca em texto', 'service_role', $q$select count(*)::text from consultas_cliente where ip_hash like '%9.9.9%'$q$, '=0');
delete from consultas_cliente;
insert into consultas_cliente (ip_hash, criado_em) select encode(sha256(convert_to('7.7.7.7:barbearia', 'UTF8')), 'hex'), now() - interval '3 hours' from generate_series(1, 30);
select t('30 consultas no dia pelo mesmo IP: a próxima é recusada', 'service_role', $q$select cliente_pelo_tel_verificado('37900000199', '7.7.7.7')::text$q$, 'erro:MUITAS_TENTATIVAS');
delete from consultas_cliente;
insert into consultas_cliente (ip_hash) select 'ip' || g from generate_series(1, 300) g;
select t('limite geral: 300 consultas na hora (muitos IPs) trava novas', 'service_role', $q$select cliente_pelo_tel_verificado('37900000199', '6.6.6.6')::text$q$, 'erro:MUITAS_TENTATIVAS');
insert into consultas_cliente (ip_hash, criado_em) values ('velho', now() - interval '3 days');
delete from consultas_cliente where ip_hash like 'ip%';
select t('consulta normal depois do limite geral passar', 'service_role', $q$select cliente_pelo_tel_verificado('37900000199', '6.6.6.6')->>'conhecido'$q$, '=false');
select t('registros com mais de 2 dias são apagados', 'service_role', $q$select count(*)::text from consultas_cliente where ip_hash = 'velho'$q$, '=0');
