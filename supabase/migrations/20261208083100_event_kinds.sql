-- The first set of event kinds. Brief section 6.
-- Schemas require what each kind needs and allow extra fields, so a newer
-- phone pack can add detail without being rejected.

create function ledger._obj(required text[], props jsonb) returns jsonb
language sql immutable as $$
  select jsonb_build_object('type', 'object', 'required', to_jsonb(required), 'properties', props)
$$;

insert into ledger.event_kind (kind, area, default_tier, sources, payload_schema, expected_gap, note) values
-- Sleep and the morning anchor
('alarm.stopped', 'sleep', 'measured', '{iphone}',
  ledger._obj('{}', '{"label":{"type":"string","maxLength":100}}'), '30 hours', 'Wake time'),
('alarm.snoozed', 'sleep', 'measured', '{iphone}',
  ledger._obj('{}', '{"label":{"type":"string","maxLength":100}}'), null, 'Snooze is off; a tripwire'),
('charger.connected', 'sleep', 'measured', '{iphone}',
  ledger._obj('{}', '{"battery":{"type":"number","minimum":0,"maximum":100}}'), '30 hours', 'Dock'),
('charger.disconnected', 'sleep', 'measured', '{iphone}',
  ledger._obj('{}', '{"battery":{"type":"number","minimum":0,"maximum":100}}'), '30 hours', 'Pick-up'),

-- Phone use
('app.opened', 'screen', 'measured', '{iphone}',
  ledger._obj('{app}', '{"app":{"type":"string","minLength":1,"maxLength":100}}'), null, null),
('app.closed', 'screen', 'measured', '{iphone}',
  ledger._obj('{}', '{"app":{"type":"string","maxLength":100}}'), null, 'Name present from iOS 27.2'),
('app.pause_choice', 'screen', 'self_reported', '{iphone}',
  ledger._obj('{app,need,proceeded}', '{"app":{"type":"string","maxLength":100},
    "need":{"enum":["calm","escape","bored","stressed","just_checking","close_it"]},
    "proceeded":{"type":"boolean"}}'), null, 'The pause screen answer'),
('screentime.reported', 'screen', 'measured', '{iphone}',
  ledger._obj('{body}', '{"body":{"type":"string","maxLength":4000}}'), null, 'Weekly alert. VERIFY capture'),

-- Places and focus
('place.arrived', 'place', 'measured', '{iphone}',
  ledger._obj('{place}', '{"place":{"type":"string","minLength":1,"maxLength":60}}'), null, null),
('place.left', 'place', 'measured', '{iphone}',
  ledger._obj('{place}', '{"place":{"type":"string","minLength":1,"maxLength":60}}'), null, null),
('focus.on', 'work', 'measured', '{iphone,mac}',
  ledger._obj('{}', '{"focus":{"type":"string","maxLength":60}}'), null, null),
('focus.off', 'work', 'measured', '{iphone,mac}',
  ledger._obj('{}', '{"focus":{"type":"string","maxLength":60}}'), null, null),

-- Body
('health.steps', 'movement', 'measured', '{iphone}',
  ledger._obj('{date,steps}', '{"date":{"type":"string","pattern":"^\\d{4}-\\d{2}-\\d{2}$"},
    "steps":{"type":"integer","minimum":0,"maximum":200000}}'), '24 hours', 'Cumulative for the date'),
('water.logged', 'body', 'self_reported', '{iphone,app}',
  ledger._obj('{}', '{"bottles":{"type":"integer","minimum":1,"maximum":5}}'), null, 'One tap per bottle'),
('lift.set', 'movement', 'self_reported', '{app}',
  ledger._obj('{exercise,kg,reps}', '{"exercise":{"type":"string","maxLength":80},
    "kg":{"type":"number","minimum":0,"maximum":500},"reps":{"type":"integer","minimum":0,"maximum":200},
    "set":{"type":"integer","minimum":1,"maximum":50}}'), null, null),
('weight.logged', 'body', 'self_reported', '{app}',
  ledger._obj('{kg}', '{"kg":{"type":"number","minimum":30,"maximum":250}}'), null, 'Optional'),
('alcohol.logged', 'body', 'self_reported', '{app,iphone}',
  ledger._obj('{drinks}', '{"drinks":{"type":"number","minimum":0,"maximum":40}}'), null, 'Optional'),

-- Clean, cravings and the slip protocol
('craving.logged', 'clean', 'self_reported', '{iphone,app}',
  ledger._obj('{need,intensity}', '{"need":{"enum":["calm","escape","stimulation","bored","reward"]},
    "intensity":{"type":"integer","minimum":1,"maximum":5},"place":{"type":"string","maxLength":60}}'), null, 'Starts the protocol'),
('craving.resolved', 'clean', 'self_reported', '{app,iphone}',
  ledger._obj('{craving_id,passed}', '{"craving_id":{"type":"string","pattern":"^[0-9a-fA-F-]{36}$"},
    "passed":{"type":"boolean"},"replacement":{"type":"string","maxLength":100},
    "seconds":{"type":"integer","minimum":0}}'), null, null),
('clean.status', 'clean', 'self_reported', '{app,iphone}',
  ledger._obj('{substance,clean}', '{"substance":{"enum":["weed","vape"]},"clean":{"type":"boolean"},
    "date":{"type":"string","pattern":"^\\d{4}-\\d{2}-\\d{2}$"}}'), '30 hours', 'One per substance per day'),
('slip.logged', 'clean', 'self_reported', '{app,iphone}',
  ledger._obj('{substance}', '{"substance":{"enum":["weed","vape","other"]},
    "what":{"type":"string","maxLength":2000},"need":{"type":"string","maxLength":100},
    "next_time":{"type":"string","maxLength":500}}'), null, 'Slip protocol'),
('nrt.used', 'clean', 'self_reported', '{iphone,app}',
  ledger._obj('{}', '{"form":{"enum":["patch","gum","lozenge","spray","inhaler","prescribed"]}}'), null, 'Nicotine replacement. Allowed; never a slip'),
('boredom.done', 'clean', 'self_reported', '{iphone,app}',
  ledger._obj('{minutes}', '{"minutes":{"type":"number","minimum":0,"maximum":120}}'), null, null),

-- Check-ins and the voice inbox
('checkin.morning', 'mind', 'self_reported', '{iphone,app}',
  ledger._obj('{energy}', '{"energy":{"type":"integer","minimum":1,"maximum":5},
    "feeling":{"enum":["bored","stressed","flat","lonely","anxious","restless","wired","calm","focused","good"]},
    "text":{"type":"string","maxLength":10000}}'), '30 hours', 'Sets the day mode'),
('checkin.evening', 'mind', 'self_reported', '{iphone,app}',
  ledger._obj('{}', '{"text":{"type":"string","maxLength":10000},
    "gratitude":{"type":"array","maxItems":10,"items":{"type":"string","maxLength":500}}}'), '30 hours', null),
('note.captured', 'mind', 'self_reported', '{iphone,app,mac}',
  ledger._obj('{text}', '{"text":{"type":"string","minLength":1,"maxLength":10000},"via":{"type":"string","maxLength":40}}'), null, 'The voice inbox'),
('forecast.sealed', 'mind', 'self_reported', '{app}',
  ledger._obj('{claim,probability,resolves_on}', '{"claim":{"type":"string","maxLength":500},
    "probability":{"type":"number","minimum":0,"maximum":1},
    "resolves_on":{"type":"string","pattern":"^\\d{4}-\\d{2}-\\d{2}$"}}'), null, null),
('forecast.resolved', 'mind', 'self_reported', '{app}',
  ledger._obj('{forecast_id,outcome}', '{"forecast_id":{"type":"string","pattern":"^[0-9a-fA-F-]{36}$"},
    "outcome":{"type":"boolean"}}'), null, null),

-- Money
('pay.tapped', 'money', 'measured', '{iphone}',
  ledger._obj('{}', '{"merchant":{"type":"string","maxLength":200},"amount":{"type":["number","string"]},
    "card":{"type":"string","maxLength":100}}'), null, 'Provisional sighting. Fields can be missing'),
('bank.notified', 'money', 'measured', '{iphone}',
  ledger._obj('{app,body}', '{"app":{"type":"string","maxLength":60},"title":{"type":"string","maxLength":500},
    "body":{"type":"string","maxLength":4000}}'), null, 'Provisional sighting. Raw text, parsed on the server'),
('txn.synced', 'money', 'measured', '{pocketsmith}',
  ledger._obj('{pocketsmith_id}', '{"pocketsmith_id":{"type":["integer","string"]}}'), '3 days', 'The settled record'),
('want.logged', 'money', 'self_reported', '{iphone,app}',
  ledger._obj('{item}', '{"item":{"type":"string","minLength":1,"maxLength":200},"amount":{"type":"number","minimum":0}}'), null, 'The 48-hour rule'),
('want.resolved', 'money', 'self_reported', '{app}',
  ledger._obj('{want_id,outcome}', '{"want_id":{"type":"string","pattern":"^[0-9a-fA-F-]{36}$"},
    "outcome":{"enum":["bought","skipped"]}}'), null, null),
('spend.judgement', 'money', 'self_reported', '{app}',
  ledger._obj('{txn_id,worth_it}', '{"txn_id":{"type":"string","maxLength":100},"worth_it":{"type":"boolean"}}'), null, 'Monday swipe'),
('super.balance', 'money', 'self_reported', '{app}',
  ledger._obj('{amount,as_at}', '{"amount":{"type":"number","minimum":0},
    "as_at":{"type":"string","pattern":"^\\d{4}-\\d{2}-\\d{2}$"}}'), null, 'Quarterly'),

-- Plan and calendar
('plan.block_done', 'plan', null, '{app,claude}',
  ledger._obj('{block_id}', '{"block_id":{"type":"string","maxLength":100},"reason":{"type":"string","maxLength":500}}'), null, 'Tier stated per event'),
('plan.block_skipped', 'plan', null, '{app,claude}',
  ledger._obj('{block_id}', '{"block_id":{"type":"string","maxLength":100},"reason":{"type":"string","maxLength":500}}'), null, 'Tier stated per event'),
('calendar.snapshot', 'plan', 'measured', '{iphone}',
  ledger._obj('{events}', '{"events":{"type":"array","maxItems":100}}'), null, 'Slice 2'),

-- Liveness and testing
('heartbeat', 'ops', 'measured', '{iphone,mac}',
  ledger._obj('{}', '{"battery":{"type":"number","minimum":0,"maximum":100},
    "os":{"type":"string","maxLength":40},"pack":{"type":"string","maxLength":40}}'), '20 hours', 'Liveness and iOS version'),
('test.ping', 'ops', 'measured', '{iphone,app,pocketsmith,trading,claude,mac}',
  ledger._obj('{}', '{"note":{"type":"string","maxLength":200}}'), null, 'Proof that a path works. Excluded from every count');

drop function ledger._obj(text[], jsonb);
