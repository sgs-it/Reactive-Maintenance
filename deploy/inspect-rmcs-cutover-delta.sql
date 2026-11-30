SET TIME ZONE 'UTC';

SELECT jsonb_build_object(
  'requests', (
    SELECT coalesce(jsonb_object_agg(id::text, jsonb_build_object(
      'code', code, 'status', status, 'progress', progress, 'fields', fields)), '{}'::jsonb)
    FROM rmcs.complaints request
    CROSS JOIN LATERAL (
      SELECT jsonb_object_agg(key, encode(sha256(convert_to(value::text, 'UTF8')), 'hex')) AS fields
      FROM jsonb_each(to_jsonb(request))
    ) fingerprint
  ),
  'history', (
    SELECT coalesce(jsonb_object_agg(id::text, jsonb_build_object(
      'request', complaint_id, 'action', action, 'status', status,
      'created_at', created_at,
      'fingerprint', encode(sha256(convert_to(to_jsonb(entry)::text, 'UTF8')), 'hex'))), '{}'::jsonb)
    FROM rmcs.complaint_history entry
  )
);
