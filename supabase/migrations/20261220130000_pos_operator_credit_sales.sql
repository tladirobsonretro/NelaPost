-- POS operator role and credit sales with auditable payment history.
alter table public.business_members drop constraint if exists business_members_role_check;
alter table public.business_members add constraint business_members_role_check
  check (role in ('owner','manager','staff','viewer','pos_operator'));

alter table public.business_sales
  add column if not exists customer_name text,
  add column if not exists customer_phone text,
  add column if not exists payment_status text not null default 'paid',
  add column if not exists amount_paid numeric(12,2) not null default 0,
  add column if not exists created_by uuid default auth.uid();

update public.business_sales set amount_paid = revenue where payment_status = 'paid' and amount_paid = 0 and revenue > 0;

alter table public.business_sales drop constraint if exists business_sales_payment_status_check;
alter table public.business_sales add constraint business_sales_payment_status_check
  check (payment_status in ('unpaid','partially_paid','paid'));
alter table public.business_sales drop constraint if exists business_sales_amount_paid_check;
alter table public.business_sales add constraint business_sales_amount_paid_check
  check (amount_paid >= 0 and amount_paid <= revenue);

create table if not exists public.business_sale_payments (
  id uuid primary key default gen_random_uuid(),
  business_id text not null,
  sale_id uuid not null references public.business_sales(id) on delete cascade,
  amount numeric(12,2) not null check (amount > 0),
  payment_method text not null,
  received_by uuid not null default auth.uid(),
  received_at timestamptz not null default now(),
  notes text not null default ''
);
create index if not exists business_sale_payments_sale_idx
  on public.business_sale_payments (business_id, sale_id, received_at desc);
alter table public.business_sale_payments enable row level security;

create or replace function private.is_business_pos_operator(p_business_id text)
returns boolean language sql stable security definer
set search_path = public, auth
as $$
  select exists (
    select 1 from public.business_members m
    where m.business_id = p_business_id and m.active = true
      and lower(m.email) = lower(coalesce(auth.jwt()->>'email',''))
      and m.role = 'pos_operator'
  );
$$;

create or replace function private.is_business_manager(p_business_id text)
returns boolean language sql stable security definer
set search_path = public, auth
as $$
  select exists (
    select 1 from public.business_members m
    where m.business_id = p_business_id and m.active = true
      and lower(m.email) = lower(coalesce(auth.jwt()->>'email',''))
      and m.role in ('owner','manager','staff','viewer')
  );
$$;

-- Inventory is readable by POS operators, but only owners/managers can change it.
drop policy if exists business_products_member_access on public.business_products;
create policy business_products_member_read on public.business_products
  for select to authenticated using (private.is_business_member(business_id));
create policy business_products_manager_write on public.business_products
  for all to authenticated using (private.is_business_manager(business_id))
  with check (private.is_business_manager(business_id));

drop policy if exists business_staff_member_access on public.business_staff;
create policy business_staff_member_read on public.business_staff
  for select to authenticated using (private.is_business_member(business_id));
create policy business_staff_manager_write on public.business_staff
  for all to authenticated using (private.is_business_manager(business_id))
  with check (private.is_business_manager(business_id));


-- Keep private sales evidence out of POS-only accounts.
drop policy if exists "CornerCo members can view sales evidence" on storage.objects;
drop policy if exists "CornerCo members can upload sales evidence" on storage.objects;
drop policy if exists "CornerCo members can delete sales evidence" on storage.objects;
create policy business_sales_evidence_manager_read on storage.objects
  for select to authenticated using (
    bucket_id='business-sales-evidence'
    and (storage.foldername(name))[1]='cornerco'
    and private.is_business_manager('cornerco')
  );
create policy business_sales_evidence_manager_insert on storage.objects
  for insert to authenticated with check (
    bucket_id='business-sales-evidence'
    and (storage.foldername(name))[1]='cornerco'
    and private.is_business_manager('cornerco')
  );
create policy business_sales_evidence_manager_delete on storage.objects
  for delete to authenticated using (
    bucket_id='business-sales-evidence'
    and (storage.foldername(name))[1]='cornerco'
    and private.is_business_manager('cornerco')
  );

-- Sales, expenses, cash-ups and invoices are private to owners/managers.
drop policy if exists business_sales_member_access on public.business_sales;
create policy business_sales_manager_access on public.business_sales
  for all to authenticated using (private.is_business_manager(business_id))
  with check (private.is_business_manager(business_id));

drop policy if exists business_expenses_member_access on public.business_expenses;
create policy business_expenses_manager_access on public.business_expenses
  for all to authenticated using (private.is_business_manager(business_id))
  with check (private.is_business_manager(business_id));

drop policy if exists business_cashups_member_access on public.business_cashups;
create policy business_cashups_manager_access on public.business_cashups
  for all to authenticated using (private.is_business_manager(business_id))
  with check (private.is_business_manager(business_id));

drop policy if exists business_invoices_member_create on public.business_invoices;
drop policy if exists business_invoices_member_delete on public.business_invoices;
drop policy if exists business_invoices_member_read on public.business_invoices;
drop policy if exists business_invoices_member_update on public.business_invoices;
create policy business_invoices_manager_access on public.business_invoices
  for all to authenticated using (private.is_business_manager(business_id))
  with check (private.is_business_manager(business_id));

drop policy if exists "CornerCo members can view external sales records" on public.business_external_sales_records;
drop policy if exists "CornerCo members can add external sales records" on public.business_external_sales_records;
drop policy if exists "CornerCo members can delete external sales records" on public.business_external_sales_records;
create policy business_external_sales_manager_access on public.business_external_sales_records
  for all to authenticated using (business_id = 'cornerco' and private.is_business_manager(business_id))
  with check (business_id = 'cornerco' and private.is_business_manager(business_id));

drop policy if exists business_sale_payments_manager_access on public.business_sale_payments;
create policy business_sale_payments_manager_access on public.business_sale_payments
  for select to authenticated using (private.is_business_manager(business_id));

grant select on public.business_products, public.business_staff to authenticated;
grant select, insert, update, delete on public.business_products, public.business_staff to authenticated;
grant select on public.business_sales, public.business_expenses, public.business_cashups,
  public.business_invoices, public.business_external_sales_records, public.business_sale_payments to authenticated;

-- Existing sale writer is no longer callable directly. The wrapper performs the stock deduction
-- and the credit metadata update in one transaction under the authenticated caller's identity.
revoke all on function public.complete_business_sale(text,text,text,jsonb,timestamptz) from public, anon, authenticated;

create or replace function public.record_business_sale(
  p_business_id text,
  p_staff_name text,
  p_payment_method text,
  p_items jsonb,
  p_created_at timestamptz default now(),
  p_customer_name text default null,
  p_customer_phone text default null,
  p_amount_paid numeric default null
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, private, auth
as $$
declare
  v_sale jsonb;
  v_sale_id uuid;
  v_total numeric;
  v_paid numeric;
  v_status text;
begin
  if auth.uid() is null or not private.is_business_member(p_business_id) or not exists (
    select 1 from public.business_members m where m.business_id=p_business_id and m.active=true
      and lower(m.email)=lower(coalesce(auth.jwt()->>'email','')) and m.role in ('owner','manager','staff','viewer','pos_operator')
  ) then
    raise exception 'You do not have permission to process POS sales for this business.';
  end if;
  if p_amount_paid is not null and (p_amount_paid < 0 or p_amount_paid::text in ('NaN','Infinity','-Infinity')) then
    raise exception 'Payment received must be zero or more.';
  end if;
  if p_amount_paid is not null and coalesce(trim(p_customer_name),'') = '' then
    raise exception 'Enter the customer name for a credit sale.';
  end if;

  v_sale := public.complete_business_sale(
    p_business_id, p_staff_name,
    case when p_amount_paid is not null and p_amount_paid = 0 then 'Credit' else p_payment_method end,
    p_items, p_created_at
  );
  v_sale_id := (v_sale->>'id')::uuid;
  v_total := (v_sale->>'revenue')::numeric;
  v_paid := case when p_amount_paid is null then v_total else least(p_amount_paid,v_total) end;
  if v_paid >= v_total then v_status := 'paid';
  elsif v_paid > 0 then v_status := 'partially_paid';
  else v_status := 'unpaid';
  end if;

  update public.business_sales
    set customer_name = nullif(trim(p_customer_name),''),
        customer_phone = nullif(trim(p_customer_phone),''),
        payment_status = v_status,
        amount_paid = v_paid,
        created_by = auth.uid(),
        payment_method = case when v_status = 'unpaid' then 'Credit' else p_payment_method end
    where id = v_sale_id and business_id = p_business_id;

  if v_paid > 0 then
    insert into public.business_sale_payments(business_id,sale_id,amount,payment_method,received_by,received_at)
    values(p_business_id,v_sale_id,v_paid,p_payment_method,auth.uid(),coalesce(p_created_at,now()));
  end if;

  return v_sale || jsonb_build_object('payment_status',v_status,'amount_paid',v_paid,'balance_due',v_total-v_paid);
end;
$$;

create or replace function public.record_business_sale_payment(
  p_business_id text,
  p_sale_id uuid,
  p_amount numeric,
  p_payment_method text,
  p_notes text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, private, auth
as $$
declare
  v_sale public.business_sales%rowtype;
  v_new_paid numeric;
  v_new_status text;
begin
  if auth.uid() is null or not private.is_business_member(p_business_id) or not exists (
    select 1 from public.business_members m where m.business_id=p_business_id and m.active=true
      and lower(m.email)=lower(coalesce(auth.jwt()->>'email','')) and m.role in ('owner','manager','staff','viewer','pos_operator')
  ) then
    raise exception 'You do not have permission to collect POS payments for this business.';
  end if;
  if p_amount is null or p_amount <= 0 or p_amount::text in ('NaN','Infinity','-Infinity') then
    raise exception 'Enter a payment amount greater than zero.';
  end if;
  if coalesce(trim(p_payment_method),'') = '' then
    raise exception 'Choose a payment method.';
  end if;

  select * into v_sale from public.business_sales
  where id = p_sale_id and business_id = p_business_id
    and payment_status <> 'paid' and status = 'completed'
  for update;
  if not found then raise exception 'Outstanding sale not found.'; end if;
  if p_amount > v_sale.revenue - v_sale.amount_paid then
    raise exception 'Payment exceeds the outstanding balance of %.', v_sale.revenue-v_sale.amount_paid;
  end if;

  insert into public.business_sale_payments(business_id,sale_id,amount,payment_method,received_by,notes)
  values(p_business_id,p_sale_id,p_amount,trim(p_payment_method),auth.uid(),coalesce(p_notes,''));

  v_new_paid := v_sale.amount_paid + p_amount;
  v_new_status := case when v_new_paid >= v_sale.revenue then 'paid'
    when v_new_paid > 0 then 'partially_paid' else 'unpaid' end;
  update public.business_sales
    set amount_paid=v_new_paid, payment_status=v_new_status,
        payment_method=case when v_new_status='paid' then trim(p_payment_method) else 'Credit' end
    where id=p_sale_id and business_id=p_business_id;

  return jsonb_build_object('sale_id',p_sale_id,'amount_paid',v_new_paid,
    'balance_due',v_sale.revenue-v_new_paid,'payment_status',v_new_status);
end;
$$;

revoke all on function public.record_business_sale(text,text,text,jsonb,timestamptz,text,text,numeric) from public;
revoke all on function public.record_business_sale_payment(text,uuid,numeric,text,text) from public;
grant execute on function public.record_business_sale(text,text,text,jsonb,timestamptz,text,text,numeric) to authenticated;
grant execute on function public.record_business_sale_payment(text,uuid,numeric,text,text) to authenticated;

grant select on public.business_sale_payments to authenticated;

create or replace function public.get_business_outstanding_sales(p_business_id text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, private, auth
as $fn$
declare v_rows jsonb;
begin
  if auth.uid() is null or not private.is_business_member(p_business_id) or not exists (
    select 1 from public.business_members m where m.business_id=p_business_id and m.active=true
      and lower(m.email)=lower(coalesce(auth.jwt()->>'email','')) and m.role in ('owner','manager','staff','viewer','pos_operator')
  ) then
    raise exception 'You do not have permission to view customer balances for this business.';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',s.id,'staff_name',s.staff_name,'customer_name',s.customer_name,
    'customer_phone',s.customer_phone,'revenue',s.revenue,'amount_paid',s.amount_paid,
    'payment_status',s.payment_status,'created_at',s.created_at
  ) order by s.created_at desc),'[]'::jsonb)
  into v_rows
  from public.business_sales s
  where s.business_id=p_business_id and s.status='completed' and s.payment_status<>'paid';
  return v_rows;
end;
$fn$;

revoke all on function public.get_business_outstanding_sales(text) from public;
grant execute on function public.get_business_outstanding_sales(text) to authenticated;



-- Financial summary RPCs must not become a back door around table RLS.
create or replace function public.get_business_sales_summary(p_business_id text, p_period text)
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
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  if p_period not in ('today','this_week','last_week','last_month','all_time') then
    raise exception 'Unsupported summary period.';
  end if;
  if not private.is_business_manager(p_business_id) then
    raise exception 'Only business owners and managers can view financial summaries.';
  end if;

  v_local_now := now() at time zone 'Africa/Johannesburg';
  if p_period = 'today' then
    v_start := date_trunc('day',v_local_now) at time zone 'Africa/Johannesburg';
    v_end := v_start + interval '1 day';
  elsif p_period = 'this_week' then
    v_start := date_trunc('week',v_local_now) at time zone 'Africa/Johannesburg';
    v_end := now();
  elsif p_period = 'last_week' then
    v_start := (date_trunc('week',v_local_now)-interval '1 week') at time zone 'Africa/Johannesburg';
    v_end := v_start + interval '1 week';
  elsif p_period = 'last_month' then
    v_start := (date_trunc('month',v_local_now)-interval '1 month') at time zone 'Africa/Johannesburg';
    v_end := v_start + interval '1 month';
  end if;

  select coalesce(sum(s.revenue),0),coalesce(sum(s.cogs),0),count(*)
  into v_revenue,v_cogs,v_transactions
  from public.business_sales s
  where s.business_id=p_business_id and s.status is distinct from 'voided'
    and (p_period='all_time' or (s.created_at>=v_start and s.created_at<v_end));

  select coalesce(sum(e.amount),0) into v_operating_expenses
  from public.business_expenses e
  where e.business_id=p_business_id and e.expense_type='operating'
    and (p_period='all_time' or (e.created_at>=v_start and e.created_at<v_end));

  return jsonb_build_object(
    'period',p_period,
    'start_at',case when p_period='all_time' then null else v_start end,
    'end_at',case when p_period='all_time' then null else v_end end,
    'revenue',v_revenue,'cogs',v_cogs,
    'operating_expenses',v_operating_expenses,'transactions',v_transactions
  );
end;
$$;


-- POS-only accounts must not use the wider NelaPost social publishing workspace,
-- even through direct Supabase requests that bypass the page navigation.
create or replace function private.is_business_pos_limited_user()
returns boolean
language sql
stable
security definer
set search_path = public, auth
as $pos$
  select exists (
    select 1 from public.business_members m
    where m.active = true
      and lower(m.email) = lower(coalesce(auth.jwt()->>'email',''))
      and m.role = 'pos_operator'
  );
$pos$;

drop policy if exists pos_limited_users_block_posts on public.posts;
create policy pos_limited_users_block_posts on public.posts
  as restrictive for all to authenticated
  using (not private.is_business_pos_limited_user())
  with check (not private.is_business_pos_limited_user());

drop policy if exists pos_limited_users_block_post_targets on public.post_targets;
create policy pos_limited_users_block_post_targets on public.post_targets
  as restrictive for all to authenticated
  using (not private.is_business_pos_limited_user())
  with check (not private.is_business_pos_limited_user());

drop policy if exists pos_limited_users_block_social_connections on public.social_connections;
create policy pos_limited_users_block_social_connections on public.social_connections
  as restrictive for all to authenticated
  using (not private.is_business_pos_limited_user())
  with check (not private.is_business_pos_limited_user());

drop policy if exists pos_limited_users_block_media_bucket on storage.objects;
create policy pos_limited_users_block_media_bucket on storage.objects
  as restrictive for all to authenticated
  using (bucket_id <> 'nelapost-media' or not private.is_business_pos_limited_user())
  with check (bucket_id <> 'nelapost-media' or not private.is_business_pos_limited_user());
