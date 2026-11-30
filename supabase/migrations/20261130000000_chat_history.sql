begin;

create table if not exists public.chat_conversations (
  user_id uuid not null references auth.users (id) on delete cascade,
  conversation_id text not null,
  messages jsonb not null default '[]'::jsonb
    check (jsonb_typeof(messages) = 'array'),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  primary key (user_id, conversation_id)
);

create index if not exists chat_conversations_history_idx
  on public.chat_conversations (user_id, updated_at desc, conversation_id)
  where deleted_at is null;

alter table public.chat_conversations enable row level security;
revoke all on public.chat_conversations from public, anon, authenticated;
grant select, insert, update on public.chat_conversations to authenticated;

drop policy if exists chat_conversations_select_own on public.chat_conversations;
create policy chat_conversations_select_own on public.chat_conversations
  for select to authenticated using ((select auth.uid()) = user_id);

drop policy if exists chat_conversations_insert_own on public.chat_conversations;
create policy chat_conversations_insert_own on public.chat_conversations
  for insert to authenticated with check ((select auth.uid()) = user_id);

drop policy if exists chat_conversations_update_own on public.chat_conversations;
create policy chat_conversations_update_own on public.chat_conversations
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

create or replace function public.save_chat_conversation(
  p_user_id uuid, p_conversation_id text, p_messages jsonb
) returns void
language plpgsql security invoker set search_path = ''
as $$
begin
  if auth.uid() is distinct from p_user_id or p_user_id is null then
    raise exception 'Account mismatch' using errcode = '42501';
  end if;

  insert into public.chat_conversations as chat
    (user_id, conversation_id, messages, updated_at)
  values (
    p_user_id, p_conversation_id, p_messages,
    (select max((entry->>'time')::timestamptz)
      from jsonb_array_elements(p_messages) as incoming(entry))
  )
  on conflict (user_id, conversation_id) do update
    set messages = (
      select jsonb_agg(entry order by (entry->>'time')::timestamptz, entry)
      from (
        select distinct entry
        from jsonb_array_elements(chat.messages || excluded.messages) as combined(entry)
      ) as unique_messages
    ),
    updated_at = greatest(chat.updated_at, excluded.updated_at)
    where chat.deleted_at is null;
end;
$$;

create or replace function public.delete_chat_conversation(
  p_user_id uuid, p_conversation_id text
) returns void
language plpgsql security invoker set search_path = ''
as $$
begin
  if auth.uid() is distinct from p_user_id or p_user_id is null then
    raise exception 'Account mismatch' using errcode = '42501';
  end if;

  -- Keep the ID so a late reply or a legacy import cannot recreate the chat.
  insert into public.chat_conversations (user_id, conversation_id, deleted_at)
  values (p_user_id, p_conversation_id, now())
  on conflict (user_id, conversation_id) do update
    set messages = '[]'::jsonb, deleted_at = now();
end;
$$;

revoke all on function public.save_chat_conversation(uuid, text, jsonb) from public, anon;
revoke all on function public.delete_chat_conversation(uuid, text) from public, anon;
grant execute on function public.save_chat_conversation(uuid, text, jsonb) to authenticated;
grant execute on function public.delete_chat_conversation(uuid, text) to authenticated;

commit;
