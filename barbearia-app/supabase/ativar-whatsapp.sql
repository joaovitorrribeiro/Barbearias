-- =====================================================================
-- Rode SÓ quando for ligar o WhatsApp automático (README, etapa 6).
-- Agenda o robô de envio para rodar a cada minuto.
-- Troque SEU-PROJETO e o SEGREDO (o mesmo valor do CRON_SECRET).
-- =====================================================================
create extension if not exists pg_cron;
create extension if not exists pg_net;

-- Guarda o segredo no cofre do Supabase em vez de deixá-lo escrito no agendamento
select vault.create_secret('TROQUE-POR-UM-SEGREDO-LONGO', 'cron_secret');

select cron.schedule(
  'enviar-whatsapp',
  '* * * * *',
  $$
  select net.http_post(
    url     := 'https://SEU-PROJETO.supabase.co/functions/v1/enviar-whatsapp',
    headers := jsonb_build_object(
                 'Content-Type', 'application/json',
                 'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'cron_secret')),
    body    := '{}'::jsonb
  );
  $$
);

-- Para pausar os envios:   select cron.unschedule('enviar-whatsapp');
-- Para ver as execuções:   select * from cron.job_run_details order by start_time desc limit 20;
