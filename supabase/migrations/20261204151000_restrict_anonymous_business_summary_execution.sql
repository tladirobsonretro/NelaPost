revoke all on function public.get_business_sales_summary(text, text) from public, anon;
grant execute on function public.get_business_sales_summary(text, text) to authenticated;
