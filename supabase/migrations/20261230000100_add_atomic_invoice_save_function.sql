create or replace function public.save_glass_invoice(payload jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_customer_id uuid;
  v_invoice_id uuid;
  v_invoice_number text;
  v_phone text := nullif(trim(payload->>'customer_mobile'), '');
  v_customer_name text := nullif(trim(payload->>'customer_name'), '');
  v_item jsonb;
begin
  if v_owner is null then
    raise exception 'Authentication required';
  end if;
  if v_customer_name is null then
    raise exception 'Customer name is required';
  end if;
  if v_phone is not null then
    insert into public.customers(owner_id, name, phone, address)
    values (v_owner, v_customer_name, v_phone, nullif(payload->>'customer_address',''))
    on conflict (owner_id, phone) do update
      set name = excluded.name,
          address = excluded.address,
          updated_at = now()
    returning id into v_customer_id;
  else
    insert into public.customers(owner_id, name, phone, address)
    values (v_owner, v_customer_name, null, nullif(payload->>'customer_address',''))
    returning id into v_customer_id;
  end if;

  if nullif(payload->>'id','') is not null then
    update public.invoices set
      customer_id = v_customer_id,
      customer_name = v_customer_name,
      customer_mobile = v_phone,
      customer_address = nullif(payload->>'customer_address',''),
      invoice_date = coalesce(nullif(payload->>'invoice_date','')::date, current_date),
      delivery_date = nullif(payload->>'delivery_date','')::date,
      work_reference = nullif(payload->>'work_reference',''),
      payment_method = coalesce(nullif(payload->>'payment_method',''), 'Cash'),
      payment_status = coalesce(nullif(payload->>'payment_status',''), 'Pending'),
      subtotal = coalesce((payload->>'subtotal')::numeric,0),
      labour_charges = coalesce((payload->>'labour_charges')::numeric,0),
      discount = coalesce((payload->>'discount')::numeric,0),
      grand_total = coalesce((payload->>'grand_total')::numeric,0),
      amount_received = coalesce((payload->>'amount_received')::numeric,0),
      remarks = nullif(payload->>'remarks',''),
      updated_at = now()
    where id = (payload->>'id')::uuid and owner_id = v_owner and cancelled = false
    returning id, invoice_number into v_invoice_id, v_invoice_number;
    if v_invoice_id is null then
      raise exception 'Invoice not found or already cancelled';
    end if;
    delete from public.invoice_items where invoice_id = v_invoice_id and owner_id = v_owner;
  else
    insert into public.invoices(
      owner_id, customer_id, customer_name, customer_mobile, customer_address,
      invoice_date, delivery_date, work_reference, payment_method, payment_status,
      subtotal, labour_charges, discount, grand_total, amount_received, remarks
    ) values (
      v_owner, v_customer_id, v_customer_name, v_phone,
      nullif(payload->>'customer_address',''),
      coalesce(nullif(payload->>'invoice_date','')::date, current_date),
      nullif(payload->>'delivery_date','')::date,
      nullif(payload->>'work_reference',''),
      coalesce(nullif(payload->>'payment_method',''), 'Cash'),
      coalesce(nullif(payload->>'payment_status',''), 'Pending'),
      coalesce((payload->>'subtotal')::numeric,0),
      coalesce((payload->>'labour_charges')::numeric,0),
      coalesce((payload->>'discount')::numeric,0),
      coalesce((payload->>'grand_total')::numeric,0),
      coalesce((payload->>'amount_received')::numeric,0),
      nullif(payload->>'remarks','')
    ) returning id, invoice_number into v_invoice_id, v_invoice_number;
  end if;

  for v_item in select value from jsonb_array_elements(coalesce(payload->'items','[]'::jsonb))
  loop
    insert into public.invoice_items(
      owner_id, invoice_id, description, thickness_mm, calculation_method,
      height_in, width_in, quantity, rate, amount
    ) values (
      v_owner, v_invoice_id,
      coalesce(nullif(v_item->>'description',''),'Glass / work'),
      nullif(v_item->>'thickness_mm','')::numeric,
      coalesce(nullif(v_item->>'calculation_method',''),'piece'),
      nullif(v_item->>'height_in','')::numeric,
      nullif(v_item->>'width_in','')::numeric,
      coalesce((v_item->>'quantity')::numeric,1),
      coalesce((v_item->>'rate')::numeric,0),
      coalesce((v_item->>'amount')::numeric,0)
    );
  end loop;

  return jsonb_build_object('id',v_invoice_id,'invoice_number',v_invoice_number,'customer_id',v_customer_id);
end;
$$;

revoke all on function public.save_glass_invoice(jsonb) from public, anon;
grant execute on function public.save_glass_invoice(jsonb) to authenticated;
