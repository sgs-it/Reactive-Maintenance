SELECT jsonb_build_object(
  'auth_accounts', (SELECT count(*) FROM auth.users),
  'password_accounts', (SELECT count(*) FROM auth.users WHERE nullif(encrypted_password,'') IS NOT NULL),
  'identities', (SELECT count(*) FROM auth.identities),
  'mfa_factors', (SELECT count(*) FROM auth.mfa_factors),
  'profiles', (SELECT count(*) FROM rmcs.users),
  'active_confirmed_profiles', (
    SELECT count(*) FROM rmcs.users u JOIN auth.users a ON a.id=u.auth_user_id
    WHERE u.active AND a.email_confirmed_at IS NOT NULL AND lower(a.email)=u.email
  ),
  'projects', (SELECT count(*) FROM rmcs.jobs),
  'job_access', (SELECT count(*) FROM rmcs.job_access),
  'requests', (SELECT count(*) FROM rmcs.complaints),
  'history', (SELECT count(*) FROM rmcs.complaint_history),
  'photo_uploads', (SELECT count(*) FROM rmcs.photo_uploads),
  'photo_references', (
    SELECT count(*) FROM rmcs.photos
  ),
  'photo_fingerprint', (
    SELECT md5(coalesce(string_agg(md5(to_jsonb(p)::text), '' ORDER BY id), '')) FROM rmcs.photos p
  ),
  'project_photo_uploads', (SELECT count(*) FROM rmcs.project_photo_uploads),
  'project_photo_fingerprint', (
    SELECT md5(coalesce(string_agg(md5(to_jsonb(p)::text), '' ORDER BY to_jsonb(p)::text), ''))
    FROM rmcs.project_photo_uploads p
  )
);
