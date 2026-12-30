create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create sequence if not exists public.gc_invoice_number_seq start 1;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'GLASS CENTER Owner',
  shop_name text not null default 'GLASS CENTER',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.customers (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  name text not null,
  phone text,
  address text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, owner_id),
  unique (owner_id, phone)
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  name text not null,
  thickness_mm numeric(7,2),
  calculation_method text not null default 'piece' check (calculation_method in ('piece','sqft','running_ft','fixed')),
  rate numeric(12,2) not null default 0 check (rate >= 0),
  description text,
  stock_quantity numeric(12,2),
  low_stock_threshold numeric(12,2),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, owner_id)
);

create table public.invoices (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  invoice_number text not null unique default ('GC-' || lpad(nextval('public.gc_invoice_number_seq')::text, 3, '0')),
  customer_id uuid,
  customer_name text not null,
  customer_mobile text,
  customer_address text,
  invoice_date date not null default current_date,
  delivery_date date,
  work_reference text,
  payment_method text not null default 'Cash' check (payment_method in ('Cash','UPI','Bank transfer','Credit / Pending')),
  payment_status text not null default 'Pending' check (payment_status in ('Paid','Pending','Partial')),
  subtotal numeric(14,2) not null default 0 check (subtotal >= 0),
  labour_charges numeric(14,2) not null default 0 check (labour_charges >= 0),
  discount numeric(14,2) not null default 0 check (discount >= 0),
  grand_total numeric(14,2) not null default 0 check (grand_total >= 0),
  amount_received numeric(14,2) not null default 0 check (amount_received >= 0),
  remarks text,
  cancelled boolean not null default false,
  cancelled_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, owner_id),
  constraint invoices_customer_owner_fk foreign key (customer_id, owner_id)
    references public.customers(id, owner_id) on delete set null (customer_id)
);

create table public.invoice_items (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  invoice_id uuid not null,
  description text not null,
  thickness_mm numeric(7,2),
  calculation_method text not null default 'piece' check (calculation_method in ('piece','sqft','running_ft','fixed')),
  height_in numeric(10,2),
  width_in numeric(10,2),
  quantity numeric(12,2) not null default 1 check (quantity >= 0),
  rate numeric(12,2) not null default 0 check (rate >= 0),
  amount numeric(14,2) not null default 0 check (amount >= 0),
  created_at timestamptz not null default now(),
  constraint invoice_items_invoice_owner_fk foreign key (invoice_id, owner_id)
    references public.invoices(id, owner_id) on delete cascade
);

create index customers_owner_idx on public.customers(owner_id);
create index products_owner_idx on public.products(owner_id);
create index invoices_owner_date_idx on public.invoices(owner_id, invoice_date desc);
create index invoices_owner_customer_idx on public.invoices(owner_id, customer_name);
create index invoice_items_invoice_idx on public.invoice_items(invoice_id, owner_id);

create or replace function private.handle_new_glass_center_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name, shop_name)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data ->> 'full_name', ''), 'GLASS CENTER Owner'),
    'GLASS CENTER'
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

revoke all on function private.handle_new_glass_center_user() from public, anon, authenticated;
drop trigger if exists on_glass_center_user_created on auth.users;
create trigger on_glass_center_user_created
after insert on auth.users
for each row execute function private.handle_new_glass_center_user();

alter table public.profiles enable row level security;
alter table public.customers enable row level security;
alter table public.products enable row level security;
alter table public.invoices enable row level security;
alter table public.invoice_items enable row level security;

create policy "profile owner reads own profile" on public.profiles
for select to authenticated using ((select auth.uid()) = id);
create policy "profile owner updates own profile" on public.profiles
for update to authenticated using ((select auth.uid()) = id)
with check ((select auth.uid()) = id);

create policy "owner manages own customers" on public.customers
for all to authenticated using ((select auth.uid()) = owner_id)
with check ((select auth.uid()) = owner_id);
create policy "owner manages own products" on public.products
for all to authenticated using ((select auth.uid()) = owner_id)
with check ((select auth.uid()) = owner_id);
create policy "owner manages own invoices" on public.invoices
for all to authenticated using ((select auth.uid()) = owner_id)
with check ((select auth.uid()) = owner_id);
create policy "owner manages own invoice items" on public.invoice_items
for all to authenticated using (
  (select auth.uid()) = owner_id
  and exists (select 1 from public.invoices i where i.id = invoice_id and i.owner_id = (select auth.uid()))
)
with check (
  (select auth.uid()) = owner_id
  and exists (select 1 from public.invoices i where i.id = invoice_id and i.owner_id = (select auth.uid()))
);

grant select, update on public.profiles to authenticated;
grant select, insert, update, delete on public.customers, public.products, public.invoices, public.invoice_items to authenticated;
grant usage, select on sequence public.gc_invoice_number_seq to authenticated;
