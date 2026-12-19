#!/bin/sh
set -eu

# The upstream entrypoint migrates and seeds before invoking this script.
# Replace the known seed password before opening the HTTP listener.
bin/rails runner '
  admin = User.find_by(email: "demo@dawarich.app", admin: true)
  if admin&.valid_password?("safepassword")
    password = ENV.fetch("DAWARICH_INITIAL_ADMIN_PASSWORD")
    admin.update!(password: password, password_confirmation: password)
  end
'
unset DAWARICH_INITIAL_ADMIN_PASSWORD

exec bin/rails server -p 3000 -b ::
