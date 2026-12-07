-- =====================================================================
-- RECONHECER O CLIENTE PELO CELULAR (rodar depois do melhorias.sql)
--
-- No agendamento, o cliente digita o WhatsApp primeiro. Se ele já agendou
-- antes, o site pergunta "É você, João S.?" e ele não precisa digitar o nome.
--
-- Privacidade:
--  - Quem chama é só o servidor do site (/api/agendar, depois do anti-robô).
--    O público (chave do site) não consegue chamar esta função.
--  - Para o navegador vai só o primeiro nome + a inicial do último ("João S.").
--    O nome completo fica no servidor e só é usado para gravar o agendamento.
--  - Limite de consultas por conexão (IP) e no total, contra quem tentar
--    descobrir clientes digitando números em sequência.
-- =====================================================================

create table if not exists public.consultas_cliente (
  id        bigserial primary key,
  ip_hash   text not null,
  criado_em timestamptz not null default now()
);
create index if not exists consultas_cliente_ip_idx on public.consultas_cliente (ip_hash, criado_em);
create index if not exists consultas_cliente_quando_idx on public.consultas_cliente (criado_em);
alter table public.consultas_cliente enable row level security; -- sem regras: ninguém lê pelo site
revoke all on table public.consultas_cliente from public, anon, authenticated;
revoke all on sequence public.consultas_cliente_id_seq from public, anon, authenticated;
grant all on table public.consultas_cliente to service_role;
grant all on sequence public.consultas_cliente_id_seq to service_role;

-- "João Carlos da Silva" → "João S."; "Zé" → "Zé"
create or replace function public.nome_mascarado(p_nome text) returns text
language sql immutable set search_path = '' as $$
  select case when p_nome is null or btrim(p_nome) = '' then null
              when cardinality(w) = 1 then w[1]
              else w[1] || ' ' || upper(left(w[cardinality(w)], 1)) || '.' end
  from (select regexp_split_to_array(btrim(p_nome), '\s+') as w) x;
$$;

-- Último nome usado por este telefone (agendamentos ou fila de espera).
-- p_contar = true: consulta da tela (conta no limite por IP).
-- p_contar = false: o servidor buscando o nome para gravar o agendamento
--                   (o agendamento já tem o próprio limite).
create or replace function public.cliente_pelo_tel_verificado(p_tel text, p_ip text, p_contar boolean default true)
returns json language plpgsql volatile security definer set search_path = '' as $$
declare v_tel text; v_ip text; v_nome text;
begin
  if nullif(btrim(coalesce(p_ip, '')), '') is null or char_length(p_ip) > 64 then raise exception 'IP_INVALIDO'; end if;
  v_tel := public.normalizar_tel(p_tel);
  if v_tel !~ '^55[1-9][0-9][0-9]{8,9}$' then raise exception 'TELEFONE_INVALIDO'; end if;

  if p_contar then
    v_ip := encode(sha256(convert_to(btrim(p_ip) || ':barbearia', 'UTF8')), 'hex');
    if (select count(*) from public.consultas_cliente c
         where c.ip_hash = v_ip and c.criado_em > now() - interval '1 hour') >= 10
       or (select count(*) from public.consultas_cliente c
         where c.ip_hash = v_ip and c.criado_em > now() - interval '1 day') >= 30
       or (select count(*) from public.consultas_cliente c
         where c.criado_em > now() - interval '1 hour') >= 300 then
      raise exception 'MUITAS_TENTATIVAS';
    end if;
    insert into public.consultas_cliente (ip_hash) values (v_ip);
    delete from public.consultas_cliente where criado_em < now() - interval '2 days';
  end if;

  select n.nome into v_nome from (
    select a.cliente_nome as nome, a.criado_em from public.agendamentos a where a.cliente_tel = v_tel
    union all
    select l.cliente_nome, l.criado_em from public.lista_espera l where l.cliente_tel = v_tel
  ) n order by n.criado_em desc limit 1;

  return json_build_object('conhecido', v_nome is not null, 'nome', v_nome, 'apelido', public.nome_mascarado(v_nome));
end $$;

revoke execute on function public.nome_mascarado(text) from public, anon, authenticated;
revoke execute on function public.cliente_pelo_tel_verificado(text, text, boolean) from public, anon, authenticated;
grant execute on function public.cliente_pelo_tel_verificado(text, text, boolean) to service_role;
