-- =====================================================================
-- TESTES DAS MELHORIAS: equipe, próximos horários, remarcar, fila de
-- espera, retorno, avaliação, fidelidade, resultados e segurança.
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
create or replace function public.livre(s int, d date, h text, p int default null) returns text language sql as
  $$ select exists(select 1 from public.horarios_livres(s, d, p) where hora = h)::text $$;
insert into auth.users(id) values ('11111111-1111-1111-1111-111111111111'), ('22222222-2222-2222-2222-222222222222');
insert into admins values ('11111111-1111-1111-1111-111111111111');
-- 2222... é um usuário logado que NÃO é barbeiro
select (current_date + ((9 - extract(dow from current_date)::int) % 7 + 7)) as terca \gset
-- os cenários abaixo usam a grade de 15 em 15 min (o padrão de fábrica é 30)
update config set passo_min = 15;
select (:'terca'::date + 1) as quarta \gset
select (:'terca'::date + 2) as quinta \gset
\set ADM '11111111-1111-1111-1111-111111111111'
\set OUTRO '22222222-2222-2222-2222-222222222222'
-- Segundo profissional: Lucas, de quarta a sábado, com WhatsApp pessoal
insert into profissionais (nome, whatsapp, dias_semana, ordem) values ('Lucas', '5537988887777', '{3,4,5,6}', 2);
select id as lucas from profissionais where nome = 'Lucas' \gset
select id as p1 from profissionais where nome = 'Barbeiro' \gset

\echo ===== EQUIPE: AGENDA DE CADA PROFISSIONAL =====
select t('info_publica lista os 2 profissionais', 'anon', $q$select json_array_length(info_publica()->'profissionais')::text$q$, '=2');
select t('WhatsApp pessoal do profissional não vaza', 'anon', $q$select (info_publica()::text like '%88887777%')::text$q$, '=false');
select t('terça: qualquer um tem 9h', 'anon', format($q$select livre(1, %L, '09:00')$q$, :'terca'), '=true');
select t('terça: Lucas não trabalha', 'anon', format($q$select count(*)::text from horarios_livres(1, %L, %s)$q$, :'terca', :lucas), '=0');
select t('quarta: Lucas tem 9h', 'anon', format($q$select livre(1, %L, '09:00', %s)$q$, :'quarta', :lucas), '=true');
select t('1º "qualquer um" às 9h vai para o Barbeiro (ordem)', 'anon', format($q$select criar_agendamento(1, %L, '09:00', 'Cliente A', '37900000001')->>'profissional'$q$, :'quarta'), '=Barbeiro');
select t('9h continua livre (Lucas está livre)', 'anon', format($q$select livre(1, %L, '09:00')$q$, :'quarta'), '=true');
select t('2º "qualquer um" às 9h vai para o Lucas', 'anon', format($q$select criar_agendamento(1, %L, '09:00', 'Cliente B', '37900000002')->>'profissional'$q$, :'quarta'), '=Lucas');
select t('9h some para todos', 'anon', format($q$select livre(1, %L, '09:00')$q$, :'quarta'), '=false');
select t('3º às 9h é recusado', 'anon', format($q$select criar_agendamento(1, %L, '09:00', 'Cliente C', '37900000003')::text$q$, :'quarta'), 'erro');
select t('escolhe o Barbeiro às 10h', 'anon', format($q$select criar_agendamento(1, %L, '10:00', 'Cliente D', '37900000004', %s)->>'profissional'$q$, :'quarta', :p1), '=Barbeiro');
select t('10h do Barbeiro ocupado', 'anon', format($q$select livre(1, %L, '10:00', %s)$q$, :'quarta', :p1), '=false');
select t('10h do Lucas livre', 'anon', format($q$select livre(1, %L, '10:00', %s)$q$, :'quarta', :lucas), '=true');
select t('pedir Lucas na terça é recusado', 'anon', format($q$select criar_agendamento(1, %L, '11:00', 'Cliente E', '37900000005', %s)::text$q$, :'terca', :lucas), 'erro');
select t('profissional inexistente é recusado', 'anon', format($q$select criar_agendamento(1, %L, '11:00', 'Cliente E', '37900000005', 999)::text$q$, :'quarta'), 'erro');
select t('mostrar_profissional = true com 2 na equipe', 'anon', format($q$select (criar_agendamento(1, %L, '11:00', 'Cliente F', '37900000006')->>'mostrar_profissional')$q$, :'quarta'), '=true');
select t('aviso do Lucas vai para o WhatsApp dele', 'postgres', $q$select m.destino from mensagens m join agendamentos a on a.id = m.agendamento_id where a.cliente_nome = 'Cliente B' and m.tipo = 'aviso_barbeiro'$q$, '=5537988887777');
select t('aviso do Barbeiro (sem WhatsApp próprio) vai para o da barbearia', 'postgres', $q$select m.destino from mensagens m join agendamentos a on a.id = m.agendamento_id where a.cliente_nome = 'Cliente A' and m.tipo = 'aviso_barbeiro'$q$, '=5537991626434');

\echo ===== BLOQUEIOS POR PROFISSIONAL =====
select t('bloqueio só do Lucas 14h-15h', 'authenticated', format($q$with x as (insert into bloqueios(inicio,fim,profissional_id) values ((%L::date + time '14:00') at time zone 'America/Sao_Paulo', (%L::date + time '15:00') at time zone 'America/Sao_Paulo', %s) returning 1) select count(*)::text from x$q$, :'quarta', :'quarta', :lucas), '=1', :'ADM');
select t('14h: Lucas bloqueado', 'anon', format($q$select livre(1, %L, '14:00', %s)$q$, :'quarta', :lucas), '=false');
select t('14h: Barbeiro livre', 'anon', format($q$select livre(1, %L, '14:00', %s)$q$, :'quarta', :p1), '=true');
select t('14h: "qualquer um" livre', 'anon', format($q$select livre(1, %L, '14:00')$q$, :'quarta'), '=true');
select t('bloqueio geral 16h-17h', 'authenticated', format($q$with x as (insert into bloqueios(inicio,fim) values ((%L::date + time '16:00') at time zone 'America/Sao_Paulo', (%L::date + time '17:00') at time zone 'America/Sao_Paulo') returning 1) select count(*)::text from x$q$, :'quarta', :'quarta'), '=1', :'ADM');
select t('16h: ninguém', 'anon', format($q$select livre(1, %L, '16:00')$q$, :'quarta'), '=false');
select t('bloquear Lucas por cima de cliente dele: barrado', 'authenticated', format($q$with x as (insert into bloqueios(inicio,fim,profissional_id) values ((%L::date + time '09:00') at time zone 'America/Sao_Paulo', (%L::date + time '09:30') at time zone 'America/Sao_Paulo', %s) returning 1) select count(*)::text from x$q$, :'quarta', :'quarta', :lucas), 'erro', :'ADM');
select t('barbeiro lança para o Lucas por cima do bloqueio dele: barrado', 'authenticated', format($q$with x as (insert into agendamentos(servico_id,profissional_id,cliente_nome,inicio,origem) values (1,%s,'Balcão',(%L::date + time '14:00') at time zone 'America/Sao_Paulo','barbeiro') returning 1) select count(*)::text from x$q$, :lucas, :'quarta'), 'erro', :'ADM');
select t('lançado sem profissional cai no primeiro da equipe', 'authenticated', format($q$with x as (insert into agendamentos(servico_id,cliente_nome,inicio,origem) values (2,'Balcão',(%L::date + time '17:30') at time zone 'America/Sao_Paulo','barbeiro') returning profissional_id) select (profissional_id = %s)::text from x$q$, :'quarta', :p1), '=true', :'ADM');

\echo ===== PRÓXIMOS HORÁRIOS =====
select t('até 6 sugestões', 'anon', $q$select (count(*) between 1 and 6)::text from proximos_horarios(1)$q$, '=true');
select t('no máximo 2 por dia', 'anon', $q$select coalesce(max(n), 0) <= 2 from (select count(*) n from proximos_horarios(1) group by dia) x$q$, '=true');
select t('todas no futuro', 'anon', $q$select bool_and(((dia + hora::time) at time zone 'America/Sao_Paulo') > now())::text from proximos_horarios(1)$q$, '=true');
select t('só do Lucas: nunca em terça', 'anon', format($q$select coalesce(bool_and(extract(dow from dia) <> 2), true)::text from proximos_horarios(1, %s, 12)$q$, :lucas), '=true');
select t('limite absurdo é contido (máx 12)', 'anon', $q$select (count(*) <= 12)::text from proximos_horarios(1, null, 1000)$q$, '=true');

\echo ===== REMARCAR =====
select token as tok_d from agendamentos where cliente_nome = 'Cliente D' \gset
select t('pode_remarcar no link', 'anon', format($q$select ver_agendamento(%L)->>'pode_remarcar'$q$, :'tok_d'), '=true');
select t('ver_agendamento não mostra telefone', 'anon', format($q$select (ver_agendamento(%L)::text like '%%37900000004%%')::text$q$, :'tok_d'), '=false');
select t('10:15 aparece para ele (encosta no próprio horário)', 'anon', format($q$select exists(select 1 from horarios_para_remarcar(%L, %L) where hora = '10:15')::text$q$, :'tok_d', :'quarta'), '=true');
select t('10:15 não aparece para os outros', 'anon', format($q$select livre(1, %L, '10:15', %s)$q$, :'quarta', :p1), '=false');
select t('remarca para 10:15 do mesmo dia', 'anon', format($q$select remarcar_agendamento(%L, %L, '10:15')->>'ok'$q$, :'tok_d', :'quarta'), '=true');
select t('horário novo gravado', 'postgres', $q$select to_char(inicio at time zone 'America/Sao_Paulo', 'HH24:MI') from agendamentos where cliente_nome = 'Cliente D'$q$, '=10:15');
select t('nova confirmação para o cliente', 'postgres', $q$select count(*)::text from mensagens m join agendamentos a on a.id = m.agendamento_id where a.cliente_nome = 'Cliente D' and m.tipo = 'confirmacao'$q$, '=2');
select t('aviso de remarcação para o profissional', 'postgres', $q$select count(*)::text from mensagens m join agendamentos a on a.id = m.agendamento_id where a.cliente_nome = 'Cliente D' and m.tipo = 'remarcado'$q$, '=1');
select t('lembrete acompanha o horário novo', 'postgres', $q$select (m.enviar_em = horario_lembrete(a.inicio))::text from mensagens m join agendamentos a on a.id = m.agendamento_id where a.cliente_nome = 'Cliente D' and m.tipo = 'lembrete' and m.status = 'pendente'$q$, '=true');
select t('remarcar para horário ocupado: recusado', 'anon', format($q$select remarcar_agendamento(%L, %L, '09:00')::text$q$, :'tok_d', :'quarta'), 'erro');
select t('remarcar para hora inventada: recusado', 'anon', format($q$select remarcar_agendamento(%L, %L, '10:07')::text$q$, :'tok_d', :'quinta'), 'erro');
select t('2ª remarcação (outro dia) ok', 'anon', format($q$select remarcar_agendamento(%L, %L, '11:00')->>'ok'$q$, :'tok_d', :'quinta'), '=true');
select t('horário antigo (10:15 de quarta) liberado', 'anon', format($q$select livre(1, %L, '10:15', %s)$q$, :'quarta', :p1), '=true');
select t('3ª remarcação: limite', 'anon', format($q$select remarcar_agendamento(%L, %L, '13:00')::text$q$, :'tok_d', :'quinta'), 'erro');
select t('link não oferece mais remarcar', 'anon', format($q$select ver_agendamento(%L)->>'pode_remarcar'$q$, :'tok_d'), '=false');
select t('token inventado não remarca', 'anon', format($q$select remarcar_agendamento(gen_random_uuid(), %L, '13:00')::text$q$, :'quinta'), 'erro');
select t('mesmo profissional mantido', 'postgres', format($q$select (profissional_id = %s)::text from agendamentos where cliente_nome = 'Cliente D'$q$, :p1), '=true');

\echo ===== FILA DE ESPERA =====
select t('entra na fila de quarta', 'anon', format($q$select entrar_lista_espera(1, %L, 'Fila Um', '37977770011')->>'ja_estava'$q$, :'quarta'), '=false');
select t('entrar de novo não duplica', 'anon', format($q$select entrar_lista_espera(1, %L, 'Fila Um', '(37) 9 7777-0011')->>'ja_estava'$q$, :'quarta'), '=true');
select t('telefone inválido recusado', 'anon', format($q$select entrar_lista_espera(1, %L, 'Fila X', '123')::text$q$, :'quarta'), 'erro');
select t('dia no passado recusado', 'anon', $q$select entrar_lista_espera(1, (now() at time zone 'America/Sao_Paulo')::date - 1, 'Fila X', '37977770012')::text$q$, 'erro');
select t('nome com código fica como texto', 'anon', format($q$select entrar_lista_espera(1, %L, '<script>x</script>', '37977770013')->>'ok'$q$, :'quinta'), '=true');
select t('visitante não lê a fila', 'anon', 'select count(*)::text from lista_espera', 'erro');
select t('barbeiro vê a fila do dia', 'authenticated', format($q$select json_array_length(fila_do_dia(%L))::text$q$, :'quarta'), '=1', :'ADM');
select t('cancelamento libera vaga e avisa a fila', 'authenticated', $q$with x as (update agendamentos set status = 'cancelado', cancelado_por = 'barbeiro' where cliente_nome = 'Cliente A' returning 1) select count(*)::text from x$q$, '=1', :'ADM');
select t('quem estava na fila foi avisado', 'postgres', $q$select status from lista_espera where cliente_nome = 'Fila Um'$q$, '=avisado');
select t('mensagem de vaga aberta na fila do WhatsApp', 'postgres', $q$select count(*)::text from mensagens where tipo = 'vaga_aberta' and destino = '5537977770011'$q$, '=1');
select t('cliente da fila agenda a vaga', 'anon', format($q$select criar_agendamento(1, %L, '09:00', 'Fila Um', '37977770011')->>'servico'$q$, :'quarta'), '=Corte');
select t('agendamento marcado como vindo da fila', 'postgres', $q$select via_lista_espera::text from agendamentos where cliente_nome = 'Fila Um'$q$, '=true');
select t('fila atualizada para "agendou"', 'postgres', $q$select status from lista_espera where cliente_nome = 'Fila Um'$q$, '=agendou');

\echo ===== CONVITE DE RETORNO =====
update config set link_avaliacao = 'https://g.page/r/exemplo/review', retorno_dias = 30;
select t('cliente aceita convite de retorno', 'anon', format($q$select criar_agendamento(2, %L, '15:00', 'Volta Sim', '37966660001', null, true)->>'servico'$q$, :'quinta'), '=Barba');
select t('outro não aceita', 'anon', format($q$select criar_agendamento(2, %L, '15:30', 'Volta Nao', '37966660002')->>'servico'$q$, :'quinta'), '=Barba');
select t('barbeiro conclui os dois', 'authenticated', $q$with x as (update agendamentos set status = 'concluido' where cliente_nome in ('Volta Sim', 'Volta Nao') returning 1) select count(*)::text from x$q$, '=2', :'ADM');
select t('convite agendado para 30 dias depois, às 10h', 'postgres', $q$select to_char(m.enviar_em at time zone 'America/Sao_Paulo', 'HH24:MI') || ' ' || ((m.enviar_em at time zone 'America/Sao_Paulo')::date - (a.inicio at time zone 'America/Sao_Paulo')::date) from mensagens m join agendamentos a on a.id = m.agendamento_id where a.cliente_nome = 'Volta Sim' and m.tipo = 'retorno'$q$, '=10:00 30');
select t('sem consentimento, sem convite', 'postgres', $q$select count(*)::text from mensagens where destino = '5537966660002' and tipo = 'retorno'$q$, '=0');
select t('pedido de avaliação para os dois', 'postgres', $q$select count(*)::text from mensagens where destino in ('5537966660001', '5537966660002') and tipo = 'avaliacao'$q$, '=2');
select t('avaliação fica entre 9h e 20h', 'postgres', $q$select bool_and((enviar_em at time zone 'America/Sao_Paulo')::time between '09:00' and '20:00')::text from mensagens where tipo = 'avaliacao'$q$, '=true');
select t('desfazer o concluído cancela convite e avaliação', 'authenticated', $q$with x as (update agendamentos set status = 'marcado' where cliente_nome = 'Volta Nao' returning 1) select count(*)::text from x$q$, '=1', :'ADM');
select t('avaliação do desfeito cancelada', 'postgres', $q$select status from mensagens where destino = '5537966660002' and tipo = 'avaliacao'$q$, '=cancelada');
select t('concluir de novo não pede avaliação 2 vezes', 'authenticated', $q$with x as (update agendamentos set status = 'concluido' where cliente_nome = 'Volta Nao' returning 1) select (select count(*) from mensagens where destino = '5537966660002' and tipo = 'avaliacao' and status = 'pendente')::text from x$q$, '=0', :'ADM');
select token as tok_volta from agendamentos where cliente_nome = 'Volta Sim' \gset
select t('cliente que tinha convite marca de novo', 'anon', format($q$select criar_agendamento(1, %L, '16:00', 'Volta Sim', '37966660001')->>'servico'$q$, :'quinta'), '=Corte');
select t('convite pendente cancelado', 'postgres', $q$select status::text from mensagens where destino = '5537966660001' and tipo = 'retorno'$q$, '=cancelada');
select t('sair dos convites pelo link', 'anon', format($q$select sair_dos_convites(%L)->>'ok'$q$, :'tok_volta'), '=true');
select t('consentimento retirado em todos os horários dele', 'postgres', $q$select count(*)::text from agendamentos where cliente_tel = '5537966660001' and aceita_retorno$q$, '=0');
select t('sair com token inventado: erro', 'anon', $q$select sair_dos_convites(gen_random_uuid())::text$q$, 'erro');

\echo ===== FIDELIDADE =====
update config set fidelidade_meta = 3;
insert into agendamentos(servico_id,cliente_nome,cliente_tel,inicio,origem,status) values
  (1,'Fiel','37955550001', now() - interval '30 days','barbeiro','concluido'),
  (1,'Fiel','37955550001', now() - interval '20 days','barbeiro','concluido'),
  (1,'Fiel','37955550001', now() - interval '10 days','barbeiro','concluido');
select t('3 selos', 'authenticated', $q$select fidelidade_cliente('37955550001')->>'selos'$q$, '=3', :'ADM');
select token as tok_fiel from agendamentos where cliente_tel = '5537955550001' limit 1 \gset
select t('cliente vê os selos no link', 'anon', format($q$select ver_agendamento(%L)->'fidelidade'->>'selos'$q$, :'tok_fiel'), '=3');
insert into agendamentos(servico_id,cliente_nome,cliente_tel,inicio,origem,status,premio_usado,valor_cobrado_centavos) values
  (1,'Fiel','37955550001', now() - interval '2 days','barbeiro','concluido', true, 0);
select t('prêmio usado zera os selos', 'authenticated', $q$select fidelidade_cliente('37955550001')->>'selos'$q$, '=0', :'ADM');
select t('visitante não consulta fidelidade de ninguém', 'anon', $q$select fidelidade_cliente('37955550001')::text$q$, 'erro');
select t('usuário logado que não é barbeiro: barrado', 'authenticated', $q$select fidelidade_cliente('37955550001')::text$q$, 'erro', :'OUTRO');

\echo ===== MENSAGENS MANUAIS E RESULTADOS =====
update mensagens set enviar_em = now() - interval '1 minute' where tipo in ('avaliacao') and status = 'pendente';
select t('barbeiro vê o que mandar à mão', 'authenticated', $q$select (json_array_length(mensagens_manuais()) >= 1)::text$q$, '=true', :'ADM');
select id as msg_av from mensagens where tipo = 'avaliacao' and status = 'pendente' limit 1 \gset
select t('marca como enviada', 'authenticated', format($q$select marcar_mensagem(%s, true)->>'ok'$q$, :msg_av), '=true', :'ADM');
select t('marcar de novo não faz nada', 'authenticated', format($q$select marcar_mensagem(%s, true)->>'ok'$q$, :msg_av), '=false', :'ADM');
select t('visitante não vê mensagens manuais', 'anon', 'select mensagens_manuais()::text', 'erro');
select t('outro usuário não vê mensagens manuais', 'authenticated', 'select mensagens_manuais()::text', 'erro', :'OUTRO');
select t('visitante não marca mensagem', 'anon', format($q$select marcar_mensagem(%s, false)::text$q$, :msg_av), 'erro');
select t('resultados por profissional', 'authenticated', $q$select json_array_length(relatorio_extra(current_date - 30, current_date + 30)->'por_profissional')::text$q$, '=2', :'ADM');
select t('agendados pelo link contados', 'authenticated', $q$select ((relatorio_extra(current_date - 30, current_date + 30)->'app'->>'agendados_pelo_link')::int >= 5)::text$q$, '=true', :'ADM');
select t('vaga preenchida pela fila contada', 'authenticated', $q$select relatorio_extra(current_date - 30, current_date + 30)->'app'->>'vagas_preenchidas_fila'$q$, '=1', :'ADM');
select t('remarcados contados', 'authenticated', $q$select relatorio_extra(current_date - 30, current_date + 30)->'app'->>'remarcados_pelo_link'$q$, '=1', :'ADM');
select t('prêmios usados contados', 'authenticated', $q$select relatorio_extra(current_date - 30, current_date + 30)->'app'->>'premios_usados'$q$, '=1', :'ADM');
select t('visitante não vê resultados', 'anon', $q$select relatorio_extra(current_date, current_date)::text$q$, 'erro');
select t('robô recebe os dados da mensagem', 'service_role', $q$select (count(*) > 0 and bool_and(dados->>'barbearia' is not null))::text from pegar_mensagens(50)$q$, '=true');

\echo ===== SEGURANÇA DAS NOVAS PEÇAS =====
select t('visitante não lê profissionais', 'anon', 'select count(*)::text from profissionais', 'erro');
select t('visitante não cria profissional', 'anon', $q$insert into profissionais(nome) values ('Hacker')$q$, 'erro');
select t('outro usuário não lê a fila', 'authenticated', 'select count(*)::text from lista_espera', '=0', :'OUTRO');
select t('outro usuário não altera profissional', 'authenticated', $q$with x as (update profissionais set nome = 'X' returning 1) select count(*)::text from x$q$, '=0', :'OUTRO');
select t('horarios_prof é interno', 'anon', format($q$select count(*)::text from horarios_prof(1, %L, 1)$q$, :'quarta'), 'erro');
select t('escolher_prof é interno', 'anon', format($q$select escolher_prof(1, %L, '09:00')::text$q$, :'quarta'), 'erro');
select t('avisar_fila é interno', 'anon', format($q$select avisar_fila(%L, 1)::text$q$, :'quarta'), 'erro');
select t('dados_mensagem é interno', 'anon', 'select dados_mensagem(1)::text', 'erro');
select t('fidelidade_de é interno', 'anon', $q$select fidelidade_de('5537955550001')::text$q$, 'erro');
select t('limpar_mensagens_vencidas é interno', 'anon', 'select limpar_mensagens_vencidas()::text', 'erro');
select t('pegar_mensagens só para o robô', 'authenticated', 'select count(*)::text from pegar_mensagens(1)', 'erro', :'ADM');
select t('visitante não chama fila_do_dia', 'anon', $q$select fila_do_dia(current_date)::text$q$, 'erro');
select t('fila: robô lotando é contido (máx 3 dias por telefone)', 'anon', format($q$select (entrar_lista_espera(1, %L::date + 3, 'R', '37944440001') is not null and entrar_lista_espera(1, %L::date + 4, 'R', '37944440001') is not null and entrar_lista_espera(1, %L::date + 5, 'R', '37944440001') is not null and entrar_lista_espera(1, %L::date + 6, 'R', '37944440001') is not null)::text$q$, :'terca', :'terca', :'terca', :'terca'), 'erro');

\echo ===== DESATIVAR PROFISSIONAL E LGPD =====
select t('desativa o Lucas', 'authenticated', format($q$with x as (update profissionais set ativo = false where id = %s returning 1) select count(*)::text from x$q$, :lucas), '=1', :'ADM');
select t('Lucas some da tela do cliente', 'anon', $q$select json_array_length(info_publica()->'profissionais')::text$q$, '=1');
select t('Lucas sem horários', 'anon', format($q$select count(*)::text from horarios_livres(1, %L, %s)$q$, :'quinta', :lucas), '=0');
select t('LGPD: barbeiro exclui dados do cliente', 'authenticated', $q$select (excluir_dados_cliente('37977770011') is not null)::text$q$, '=true', :'ADM');
select t('LGPD: fila do cliente apagada', 'postgres', $q$select count(*)::text from lista_espera where cliente_tel = '5537977770011'$q$, '=0');
