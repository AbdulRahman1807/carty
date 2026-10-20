# frozen_string_literal: true

# app/controllers/concerns/tenant_resolution.rb
# Backward compatibility shim for legacy internal references.
# See StoreResolution concern for active single-store implementation.
require_relative "store_resolution"

TenantResolution = StoreResolution
