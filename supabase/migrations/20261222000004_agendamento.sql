-- Torneio Aker: chama o robô a cada 5 minutos, das 8h às 20h59 (Brasília = UTC-3).
create extension if not exists pg_cron;
create extension if not exists pg_net;

create function app.call_robot() returns void language plpgsql as $$
declare c app.config;
begin
  select * into c from app.config;
  if c.project_url is null then return; end if;
  perform net.http_post(url := c.project_url || '/functions/v1/robo', body := '{}'::jsonb,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-robot-secret', c.robot_secret), timeout_milliseconds := 60000);
end $$;
revoke all on function app.call_robot() from public;

-- Rode uma vez: select app.setup_robot('https://SEU-PROJETO.supabase.co');
create function app.setup_robot(p_url text) returns text language sql as
  $$ update app.config set project_url = rtrim(p_url, '/') returning 'ok' $$;
revoke all on function app.setup_robot(text) from public;

select cron.schedule('aker-robo', '*/5 11-23 * * *', 'select app.call_robot()');
