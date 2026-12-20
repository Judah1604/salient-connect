-- Run after 01 and 02. First create each staff member under Authentication > Users in Supabase,
-- turn on multi-factor authentication for them, then paste each user's id below.
insert into staff (user_id, role, name) values
  ('PASTE-USER-ID-HERE', 'support',  'Ngozi Eze'),
  ('PASTE-USER-ID-HERE', 'reviewer', 'Tunde Bakare'),
  ('PASTE-USER-ID-HERE', 'finance',  'Aisha Musa'),
  ('PASTE-USER-ID-HERE', 'owner',    'Bidemi Oyedele');
-- To remove someone's access: update staff set active = false where user_id = '...';
