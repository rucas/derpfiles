\set client_secret `cat "$CREDENTIALS_DIRECTORY/client_secret"`

INSERT INTO settings (key, value) VALUES
  ('auth_method', 'oidc'),
  ('auth_oidc_issuer', 'https://auth.rucaslab.com'),
  ('auth_oidc_client_id', 'ytzero'),
  ('auth_oidc_client_secret', :'client_secret'),
  ('auth_oidc_scopes', 'openid profile email groups'),
  ('auth_oidc_mode', 'mapped'),
  ('auth_oidc_claim', 'preferred_username'),
  ('auth_oidc_autocreate', '1'),
  ('auth_oidc_groups_claim', 'groups'),
  ('auth_oidc_admin_group', 'ytzero-admin')
ON CONFLICT (key) DO UPDATE SET value = excluded.value;

-- The oldest profile is the owner, the only one that can change authentication.
UPDATE users SET oidc_subject = 'lucas'
WHERE id = (SELECT min(id) FROM users) AND oidc_subject IS NULL;

-- Profiles are created at first login, so their defaults come from a trigger.
-- DO NOTHING keeps whatever a profile has since chosen for itself.
CREATE OR REPLACE FUNCTION ad_free_defaults(profile bigint) RETURNS void
LANGUAGE sql AS $$
  INSERT INTO download_settings (user_id, key, value)
  VALUES (profile, 'default_player', 'direct')
  ON CONFLICT DO NOTHING;
  INSERT INTO user_settings (user_id, key, value)
  VALUES
    (profile, 'sponsorblock_enabled', '1'),
    (profile, 'sponsorblock_categories', '["sponsor"]')
  ON CONFLICT DO NOTHING;
$$;

CREATE OR REPLACE FUNCTION ad_free_defaults_trigger() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  PERFORM ad_free_defaults(NEW.id);
  RETURN NULL;
END;
$$;

CREATE OR REPLACE TRIGGER ad_free_defaults
AFTER INSERT ON users
FOR EACH ROW EXECUTE FUNCTION ad_free_defaults_trigger();

SELECT ad_free_defaults(id) FROM users \g /dev/null
