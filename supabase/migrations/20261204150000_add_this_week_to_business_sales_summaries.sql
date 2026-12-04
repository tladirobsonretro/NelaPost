create or replace function public.get_business_sales_summary(
  p_business_id text,
  p_period text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_start timestamptz;
  v_end timestamptz;
  v_revenue numeric := 0;
  v_cogs numeric := 0;
  v_transactions bigint := 0;
  v_operating_expenses numeric := 0;
  v_local_now timestamp;
begin
  if auth.uid() is null then
    raise exception 'Authentication required.';
  end if;

  if p_period not in ('today', 'this_week', 'last_week', 'last_month', 'all_time') then
    raise exception 'Unsupported summary period.';
  end if;

  if not exists (
    select 1
    from public.business_members bm
    where bm.business_id = p_business_id
      and bm.active = true
      and lower(bm.email) = lower(coalesce(auth.jwt() ->> 'email', ''))
  ) then
    raise exception 'You do not have access to this business.';
  end if;

  v_local_now := now() at time zone 'Africa/Johannesburg';

  if p_period = 'today' then
    v_start := date_trunc('day', v_local_now) at time zone 'Africa/Johannesburg';
    v_end := v_start + interval '1 day';
  elsif p_period = 'this_week' then
    v_start := date_trunc('week', v_local_now) at time zone 'Africa/Johannesburg';
    v_end := now();
  elsif p_period = 'last_week' then
    v_start := (date_trunc('week', v_local_now) - interval '1 week') at time zone 'Africa/Johannesburg';
    v_end := v_start + interval '1 week';
  elsif p_period = 'last_month' then
    v_start := (date_trunc('month', v_local_now) - interval '1 month') at time zone 'Africa/Johannesburg';
    v_end := v_start + interval '1 month';
  end if;

  select
    coalesce(sum(s.revenue), 0),
    coalesce(sum(s.cogs), 0),
    count(*)
  into v_revenue, v_cogs, v_transactions
  from public.business_sales s
  where s.business_id = p_business_id
    and s.status is distinct from 'voided'
    and (
      p_period = 'all_time'
      or (s.created_at >= v_start and s.created_at < v_end)
    );

  select coalesce(sum(e.amount), 0)
  into v_operating_expenses
  from public.business_expenses e
  where e.business_id = p_business_id
    and e.expense_type = 'operating'
    and (
      p_period = 'all_time'
      or (e.created_at >= v_start and e.created_at < v_end)
    );

  return jsonb_build_object(
    'period', p_period,
    'start_at', case when p_period = 'all_time' then null else v_start end,
    'end_at', case when p_period = 'all_time' then null else v_end end,
    'revenue', v_revenue,
    'cogs', v_cogs,
    'operating_expenses', v_operating_expenses,
    'transactions', v_transactions
  );
end;
$$;

revoke all on function public.get_business_sales_summary(text, text) from public, anon;
grant execute on function public.get_business_sales_summary(text, text) to authenticated;
