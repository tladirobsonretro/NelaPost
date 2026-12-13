-- External sales records with private supporting evidence.
create table if not exists public.business_external_sales_records (
  id uuid primary key default gen_random_uuid(),
  business_id text not null default 'cornerco',
  business_date date not null,
  amount numeric(12,2) not null check (amount > 0),
  source text not null default 'Paper',
  notes text not null default '',
  storage_path text not null,
  original_file_name text not null,
  mime_type text not null,
  file_size bigint not null check (file_size > 0 and file_size <= 15728640),
  created_by uuid not null default auth.uid(),
  created_by_email text not null default coalesce(auth.jwt() ->> 'email',''),
  created_at timestamptz not null default now(),
  constraint business_external_sales_source_check check (source in ('Paper','Spreadsheet','Other'))
);

create index if not exists business_external_sales_records_business_date_idx
  on public.business_external_sales_records (business_id, business_date desc, created_at desc);

alter table public.business_external_sales_records enable row level security;

drop policy if exists "CornerCo members can view external sales records" on public.business_external_sales_records;
create policy "CornerCo members can view external sales records"
  on public.business_external_sales_records for select to authenticated
  using (business_id = 'cornerco' and private.is_cornerco_member());

drop policy if exists "CornerCo members can add external sales records" on public.business_external_sales_records;
create policy "CornerCo members can add external sales records"
  on public.business_external_sales_records for insert to authenticated
  with check (business_id = 'cornerco' and private.is_cornerco_member() and created_by = auth.uid());

drop policy if exists "CornerCo members can delete external sales records" on public.business_external_sales_records;
create policy "CornerCo members can delete external sales records"
  on public.business_external_sales_records for delete to authenticated
  using (business_id = 'cornerco' and private.is_cornerco_member());

grant select, insert, delete on public.business_external_sales_records to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('business-sales-evidence', 'business-sales-evidence', false, 15728640, array['image/jpeg','image/png','image/webp','application/pdf'])
on conflict (id) do update set
  public = false,
  file_size_limit = 15728640,
  allowed_mime_types = array['image/jpeg','image/png','image/webp','application/pdf'];

drop policy if exists "CornerCo members can view sales evidence" on storage.objects;
create policy "CornerCo members can view sales evidence"
  on storage.objects for select to authenticated
  using (bucket_id = 'business-sales-evidence' and (storage.foldername(name))[1] = 'cornerco' and private.is_cornerco_member());

drop policy if exists "CornerCo members can upload sales evidence" on storage.objects;
create policy "CornerCo members can upload sales evidence"
  on storage.objects for insert to authenticated
  with check (bucket_id = 'business-sales-evidence' and (storage.foldername(name))[1] = 'cornerco' and private.is_cornerco_member());

drop policy if exists "CornerCo members can delete sales evidence" on storage.objects;
create policy "CornerCo members can delete sales evidence"
  on storage.objects for delete to authenticated
  using (bucket_id = 'business-sales-evidence' and (storage.foldername(name))[1] = 'cornerco' and private.is_cornerco_member());
