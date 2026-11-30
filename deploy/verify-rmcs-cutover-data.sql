SET TIME ZONE 'UTC';

WITH records AS (
  SELECT 'profiles' AS area, to_jsonb(item) - 'password_hash' AS record FROM rmcs.users item
  UNION ALL SELECT 'projects', to_jsonb(item) FROM rmcs.jobs item
  UNION ALL SELECT 'access', to_jsonb(item) FROM rmcs.job_access item
  UNION ALL SELECT 'requests', to_jsonb(item) FROM rmcs.complaints item
  UNION ALL SELECT 'history', to_jsonb(item) FROM rmcs.complaint_history item
  UNION ALL SELECT 'photos', to_jsonb(item) FROM rmcs.photos item
  UNION ALL SELECT 'request_uploads', to_jsonb(item) FROM rmcs.photo_uploads item
  UNION ALL SELECT 'project_uploads', to_jsonb(item) FROM rmcs.project_photo_uploads item
  UNION ALL SELECT 'auth_links', to_jsonb(item) FROM rmcs_auth.users item
  UNION ALL SELECT 'auth_factors', to_jsonb(item) FROM rmcs_auth.mfa_factors item
),
areas(name) AS (
  VALUES ('profiles'), ('projects'), ('access'), ('requests'), ('history'), ('photos'),
         ('request_uploads'), ('project_uploads'), ('auth_links'), ('auth_factors')
),
hashes AS (
  SELECT area, encode(sha256(convert_to(record::text, 'UTF8')), 'hex') AS digest FROM records
)
SELECT jsonb_object_agg(name, jsonb_build_object('count', row_count, 'fingerprint', fingerprint))
FROM (
  SELECT name, count(digest) AS row_count,
    encode(sha256(convert_to(coalesce(string_agg(digest, '' ORDER BY digest), ''), 'UTF8')), 'hex') AS fingerprint
  FROM areas LEFT JOIN hashes ON hashes.area = areas.name
  GROUP BY name
) result;
