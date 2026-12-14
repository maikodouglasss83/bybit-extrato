-- Avisos de compra no cartão OKX Pay.
--
-- Cada linha é um aparelho que pediu para ser avisado: o endereço público da
-- carteira (permite ler, nunca mexer), a inscrição de notificação do navegador
-- e as compras já avisadas. A função okx-notify confere as carteiras e avisa.

create table if not exists public.avisos_okx (
  user_id       uuid        primary key references auth.users (id) on delete cascade,
  endereco      text        not null check (endereco ~ '^0x[0-9a-f]{40}$'),
  inscricao     jsonb       not null,
  -- Nulo até a primeira conferência: aí ela só aprende o que já existe, para
  -- não avisar compras antigas de uma vez.
  avisadas      text[],
  verificado_em timestamptz,
  atualizado_em timestamptz not null default now()
);

comment on table public.avisos_okx is
  'Quem quer ser avisado de compras novas no cartão OKX Pay.';

alter table public.avisos_okx enable row level security;

drop policy if exists "dono cuida do proprio aviso" on public.avisos_okx;
create policy "dono cuida do proprio aviso" on public.avisos_okx
  for all to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

-- ---------------------------------------------------------------------------
-- Agendamento: a cada 10 minutos o banco chama a função.
-- ---------------------------------------------------------------------------

create extension if not exists pg_cron;
create extension if not exists pg_net;

select cron.unschedule(jobid) from cron.job where jobname = 'avisos-okx';

select cron.schedule(
  'avisos-okx',
  '*/10 * * * *',
  $$
  select net.http_post(
    url := 'https://qiounskjblncfdldwiui.supabase.co/functions/v1/okx-notify',
    headers := '{"Content-Type": "application/json"}'::jsonb,
    body := '{}'::jsonb
  );
  $$
);
