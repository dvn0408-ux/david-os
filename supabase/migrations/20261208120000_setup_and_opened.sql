-- Setup proof and the opened tap.
--
-- app.setup_status(): what the server has seen from the phone and the push
-- path, so the Setup screen ticks by evidence. app.mark_opened(): the service
-- worker records a tap on an alert. Law: every nudge records served, opened
-- and acted on. nudge.sent is not the ledger, so it may be updated.

create function app.setup_status() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with dev as (
    select d.id, d.name, d.source, d.created_at,
           (select max(e.received_at) from ledger.event e where e.device_id = d.id) as last_seen_at,
           (select max(e.occurred_at) from ledger.event e where e.device_id = d.id and e.kind = 'heartbeat') as last_heartbeat_at,
           (select count(*) from ledger.event e where e.device_id = d.id and e.kind <> 'test.ping') as events,
           (select count(*) from ledger.event e where e.device_id = d.id and e.kind = 'test.ping') as pings
      from ops.device d
     where d.revoked_at is null
  ),
  phone as (
    select * from dev where source = 'iphone' order by created_at desc limit 1
  ),
  push as (
    select (select count(*) from ops.push_subscription s where s.user_id = auth.uid() and s.revoked_at is null) as subscriptions,
           (select max(n.sent_at) from nudge.sent n join ops.push_subscription s on s.id = n.subscription_id where s.user_id = auth.uid()) as last_sent_at,
           (select n.delivered from nudge.sent n join ops.push_subscription s on s.id = n.subscription_id where s.user_id = auth.uid() order by n.sent_at desc limit 1) as last_delivered,
           (select max(n.opened_at) from nudge.sent n join ops.push_subscription s on s.id = n.subscription_id where s.user_id = auth.uid()) as last_opened_at
  )
  select case when auth.uid() is null then null else jsonb_build_object(
    'phone', (select jsonb_build_object(
                'name', name, 'made_at', created_at, 'last_seen_at', last_seen_at,
                'last_heartbeat_at', last_heartbeat_at, 'events', events, 'pings', pings)
              from phone),
    'devices', (select coalesce(jsonb_agg(jsonb_build_object(
                  'name', name, 'source', source, 'made_at', created_at,
                  'last_seen_at', last_seen_at, 'events', events, 'pings', pings) order by created_at), '[]'::jsonb)
                from dev),
    'push', (select to_jsonb(push) from push)
  ) end
$$;
revoke all on function app.setup_status() from public, anon;
grant execute on function app.setup_status() to authenticated;

-- A tap on an alert. True once, false for a second tap, a stranger or an unknown id.
create function app.mark_opened(p_id uuid) returns boolean
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_rows integer;
begin
  if auth.uid() is null or p_id is null then
    return false;
  end if;
  update nudge.sent n
     set opened_at = now()
    from ops.push_subscription s
   where n.id = p_id
     and n.opened_at is null
     and s.id = n.subscription_id
     and s.user_id = auth.uid();
  get diagnostics v_rows = row_count;
  return v_rows = 1;
end
$$;
revoke all on function app.mark_opened(uuid) from public, anon;
grant execute on function app.mark_opened(uuid) to authenticated;
