-- =====================================================================
-- TESTES DAS OPÇÕES DE UM SERVIÇO (subservicos.sql)
-- Ex.: Barba R$ 35 ganha "Só o pezinho" R$ 20, com duração própria.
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
             when espera like 'erro:%' then erro like '%' || substr(espera, 6) || '%'
             else erro is null and coalesce(res, '(null)') = substr(espera, 2) end;
  raise notice '% % → %', case when ok then 'PASSOU' else 'FALHOU' end, nome, left(coalesce('ERRO: ' || erro, coalesce(res, '(null)')), 120);
end $$;
insert into auth.users(id) values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;
insert into admins values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;
\set ADM '11111111-1111-1111-1111-111111111111'
select ((now() at time zone 'America/Sao_Paulo')::date + ((9 - extract(dow from (now() at time zone 'America/Sao_Paulo'))::int) % 7 + 7)) as terca \gset

\echo ===== SEM OPÇÕES, TUDO COMO ANTES =====
select t('os 5 serviços continuam aparecendo', 'anon', $q$select json_array_length(info_publica()->'servicos')::text$q$, '=5');
select t('serviço comum não tem serviço principal', 'anon', $q$select coalesce(info_publica()->'servicos'->0->>'pai_id', 'nenhum')$q$, '=nenhum');
select t('serviço comum agenda como antes', 'anon', format($q$select criar_agendamento(1, %L, '09:00', 'Ana Souza', '37900000201')->>'servico'$q$, :'terca'), '=Corte');

\echo ===== QUEM PODE CADASTRAR =====
select t('visitante não cria opção', 'anon', $q$insert into servicos (pai_id, variacao, nome, duracao_min, preco_centavos) values (2, 'Pezinho', 'x', 10, 100) returning 'criou'$q$, 'erro');
select t('barbeiro cria a opção "Só o pezinho" na Barba', 'authenticated', $q$insert into servicos (pai_id, variacao, nome, duracao_min, preco_centavos, ordem) values (2, '  Só   o pezinho ', 'Só o pezinho', 10, 2000, 2) returning nome$q$, '=Barba · Só o pezinho', :'ADM');
select id as pez from servicos where variacao = 'Só o pezinho' \gset
select t('visitante não lê a tabela de serviços direto', 'anon', format($q$select variacao from servicos where id = %s$q$, :pez), 'erro');
select t('barbeiro vê a opção limpa', 'authenticated', format($q$select variacao from servicos where id = %s$q$, :pez), '=Só o pezinho', :'ADM');

\echo ===== REGRAS =====
select t('opção dentro de opção é recusada', 'authenticated', format($q$insert into servicos (pai_id, variacao, nome, duracao_min, preco_centavos) values (%s, 'Meio pezinho', 'x', 5, 100) returning 'criou'$q$, :pez), 'erro:VARIACAO_INVALIDA', :'ADM');
select t('serviço que tem opções não vira opção de outro', 'authenticated', $q$update servicos set pai_id = 1 where id = 2 returning 'mudou'$q$, 'erro:VARIACAO_INVALIDA', :'ADM');
select t('serviço não é opção dele mesmo', 'authenticated', $q$update servicos set pai_id = 4 where id = 4 returning 'mudou'$q$, 'erro:VARIACAO_INVALIDA', :'ADM');
select t('opção de serviço que não existe é recusada', 'authenticated', $q$insert into servicos (pai_id, variacao, nome, duracao_min, preco_centavos) values (999, 'X', 'x', 10, 100) returning 'criou'$q$, 'erro', :'ADM');
select t('opção sem nome é recusada', 'authenticated', $q$insert into servicos (pai_id, variacao, nome, duracao_min, preco_centavos) values (2, ' ', ' ', 10, 100) returning 'criou'$q$, 'erro:VARIACAO_INVALIDA', :'ADM');
select t('serviço principal não guarda nome de opção', 'authenticated', $q$update servicos set variacao = 'lixo' where id = 3 returning coalesce(variacao, 'vazio')$q$, '=vazio', :'ADM');
select t('renomear a Barba renomeia a opção', 'authenticated', $q$update servicos set nome = 'Barba completa' where id = 2 returning 'ok'$q$, '=ok', :'ADM');
select t('opção acompanha o novo nome', 'authenticated', format($q$select nome from servicos where id = %s$q$, :pez), '=Barba completa · Só o pezinho', :'ADM');
select t('volta o nome da Barba', 'authenticated', $q$update servicos set nome = 'Barba' where id = 2 returning 'ok'$q$, '=ok', :'ADM');

\echo ===== NO AGENDAMENTO =====
select t('a opção aparece para o cliente', 'anon', $q$select json_array_length(info_publica()->'servicos')::text$q$, '=6');
select t('a opção vem logo depois da Barba', 'anon', $q$select (info_publica()->'servicos'->2)->>'nome'$q$, '=Barba · Só o pezinho');
select t('a opção diz quem é o serviço principal', 'anon', format($q$select (select x->>'pai_id' from json_array_elements(info_publica()->'servicos') x where (x->>'id')::int = %s)$q$, :pez), '=2');
select t('a opção traz o nome curto', 'anon', format($q$select (select x->>'variacao' from json_array_elements(info_publica()->'servicos') x where (x->>'id')::int = %s)$q$, :pez), '=Só o pezinho');
select t('horários livres da opção', 'anon', format($q$select (count(*) > 0)::text from horarios_livres(%s, %L)$q$, :pez, :'terca'), '=true');
select t('cliente agenda só o pezinho', 'anon', format($q$select criar_agendamento(%s, %L, '10:00', 'Bruno Lima', '37900000202')->>'servico'$q$, :pez, :'terca'), '=Barba · Só o pezinho');
select t('visitante não lê agendamentos direto', 'anon', $q$select preco_centavos::text from agendamentos where cliente_tel = '5537900000202'$q$, 'erro');
select t('barbeiro vê o preço da opção (R$ 20)', 'authenticated', $q$select preco_centavos::text from agendamentos where cliente_nome = 'Bruno Lima'$q$, '=2000', :'ADM');
select t('ocupa a duração da opção (10 min)', 'authenticated', $q$select extract(epoch from fim - inicio)::int / 60 || '' from agendamentos where cliente_nome = 'Bruno Lima'$q$, '=10', :'ADM');
select t('a Barba completa continua com o preço cheio', 'anon', format($q$select criar_agendamento(2, %L, '11:00', 'Caio Reis', '37900000203')->>'preco_centavos'$q$, :'terca'), '=3500');

\echo ===== DESLIGAR =====
select t('barbeiro desliga a Barba', 'authenticated', $q$update servicos set ativo = false where id = 2 returning 'ok'$q$, '=ok', :'ADM');
select t('com a Barba desligada, a opção some do agendamento', 'anon', $q$select json_array_length(info_publica()->'servicos')::text$q$, '=4');
select t('e não dá para agendar a opção direto', 'anon', format($q$select criar_agendamento(%s, %L, '14:00', 'Davi Nunes', '37900000204')->>'servico'$q$, :pez, :'terca'), 'erro:SERVICO_INVALIDO');
select t('barbeiro ainda lança a opção na agenda', 'authenticated', format($q$insert into agendamentos (servico_id, cliente_nome, inicio, origem) values (%s, 'Eva', (%L || ' 15:00')::timestamp at time zone 'America/Sao_Paulo', 'barbeiro') returning 'lançou'$q$, :pez, :'terca'), '=lançou', :'ADM');
select t('barbeiro liga a Barba e desliga só a opção', 'authenticated', format($q$update servicos set ativo = (id = 2) where id in (2, %s) returning 'ok'$q$, :pez), 'ok', :'ADM');
select t('só a Barba volta para o cliente', 'anon', $q$select json_array_length(info_publica()->'servicos')::text$q$, '=5');
