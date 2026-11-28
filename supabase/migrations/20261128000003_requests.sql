-- Phiếu đề nghị, dòng vật tư, bộ đếm số phiếu (data-model.md)

create type public.form_type as enum ('steel', 'other');
create type public.request_status as enum ('draft', 'in_review', 'approved', 'ordered', 'delivered', 'cancelled');

create table public.requests (
  id uuid primary key default gen_random_uuid(),
  form_type public.form_type not null,
  company_id uuid not null references public.companies(id),
  request_no text not null,
  request_no_seq int not null check (request_no_seq > 0),
  request_no_variant text not null default '',   -- "A" trong "4A/TV" (dữ liệu cũ)
  legacy_no text,
  legacy_id text unique,
  request_date date not null,
  round_label text not null default '',
  work_item_id uuid references public.work_items(id),
  requester_name text not null default '',
  requester_position text not null default '',
  addressees text[] not null default '{}',
  delivery_place text not null default '',
  receiver_name text not null default '',
  debit_company_text text not null default '',
  expected_date date,
  delivered_date date,
  note text not null default '',
  status public.request_status not null default 'draft',
  workflow_id uuid,                               -- FK thêm ở migration duyệt
  current_step_order int,
  return_reason text,
  cancelled_at timestamptz,
  cancelled_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  unique (company_id, request_no_seq, request_no_variant)
);
create index requests_company_date on public.requests (company_id, request_date desc);
create index requests_status on public.requests (status);

create table public.request_lines (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.requests(id) on delete cascade,
  line_no int not null,
  material_id uuid references public.materials(id),
  name text not null,
  unit text not null default '',
  qty_requested numeric check (qty_requested is null or qty_requested >= 0),
  qty_approved numeric check (qty_approved is null or qty_approved >= 0),
  spec_text text not null default '',
  purpose text not null default '',
  needed_date date,
  design_qty_t numeric,
  bar_length_m numeric check (bar_length_m is null or bar_length_m > 0),
  unit_weight numeric check (unit_weight is null or unit_weight > 0),
  kg_requested numeric generated always as (round(qty_requested * unit_weight * bar_length_m)) stored,
  kg_approved numeric generated always as (round(qty_approved * unit_weight * bar_length_m)) stored,
  stock_pcs numeric,
  stock_kg numeric,
  prev_pcs numeric,
  prev_kg numeric,
  free_text boolean not null default false,
  unique (request_id, line_no),
  constraint approved_le_requested check (qty_approved is null or qty_requested is null or qty_approved <= qty_requested)
);

create table public.request_counters (
  company_id uuid not null references public.companies(id),
  year int not null,                               -- 0 khi công ty không đánh lại số theo năm
  last_no int not null default 0,
  primary key (company_id, year)
);

create or replace function public.touch_updated() returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  new.updated_by := auth.uid();
  return new;
end $$;
create trigger requests_touch before update on public.requests for each row execute function public.touch_updated();
