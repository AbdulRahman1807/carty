# Carty — International Address Intelligence & Delivery Architecture

## 1. Executive Summary & Core Philosophy

Modern global e-commerce platforms (e.g., Amazon, Flipkart, Shopify) manage addressing through two fundamentally distinct concepts:
1. **Address Validity & Intelligence**: Is this a well-formed, plausible physical or postal address? Can we standardize it, identify landmarks, and suggest autocomplete options without frustrating or blocking the customer?
2. **Delivery Serviceability & Logistics SLAs**: Can our fulfillment network or courier partners physically deliver to this location right now, at what cost, and within what delivery time window?

Carty's updated architecture implements this separation through five key architectural pillars:
- **Standards-Compliant, Decoupled Metadata**: Dynamic ISO 3166 and Google `libaddressinput` metadata loaded from standalone JSON configurations rather than hardcoded application code, hot-reloading at runtime via file-mtime tracking without code redeployments.
- **Pluggable Address Intelligence**: An extensible abstraction (`AddressIntelligence`) supporting offline heuristics, Google Address Validation, Amazon Location, and OpenStreetMap Nominatim.
- **Strict Distinction Between Mock and Verified Geocoding**: Mock providers never return synthetic coordinates that could be mistaken for rooftop geocodes or used in automated carrier dispatch. `MockProvider#geocode` returns `nil` by default.
- **Non-Bypassable Internal Serviceability**: External address intelligence providers operate as advisory services only. Carty's internal business rules (`ShippingCalculator.serviceability` and `AddressValidator`) authoritatively decide order placement and serviceability. External provider downtime returns `:unable_to_verify` rather than pretending confirmation.
- **Informal Address & Landmark Preservation**: In India and emerging markets, landmark references ("Opposite Metro Pillar 124", "Behind Forum Mall") are essential for last-mile courier delivery. Carty guarantees that heuristic normalization never strips or discards user-supplied landmarks.
- **Honest, Configurable Delivery Estimates**: Replaces unbacked "Metro Express (1-2 days)" claims with honest, configurable transit estimates (`:standard` and `:remote`) backed by actual merchant logistics settings.

---

## 2. International Address Metadata Architecture

### 2.1 Google `libaddressinput` Standards & Licensing
Google's `libaddressinput` is the de facto industry standard for international postal formatting used by Chromium, Android, and global shipping platforms. Carty adopts this specification in `backend-api/config/address_metadata.json`:

```json
{
  "_metadata": {
    "standards_compliance": [
      "ISO 3166-1 alpha-2 country codes",
      "ISO 3166-2 administrative subdivision codes",
      "Google libaddressinput formatting specification (Apache License 2.0, Copyright 2014 Google Inc.)"
    ],
    "licensing": "Apache License 2.0 (Google libaddressinput components) / Open Metadata",
    "update_policy": "Hot-reloaded at runtime via file-mtime tracking without code deployment or server restart.",
    "fallback_policy": "Countries or subdivisions outside this file are handled gracefully by AddressValidator fallback rules to prevent customer lockouts."
  },
  "IN": {
    "code": "IN",
    "name": "India",
    "phone_code": "+91",
    "phone_regex": "^[6-9]\\d{9}$",
    "postal_label": "PIN Code",
    "postal_regex": "^[1-9]\\d{5}$",
    "subdivision_type": "state",
    "subdivision_label": "State / Union Territory",
    "subdivision_required": true,
    "fmt": "%N%n%O%n%A%n%C, %S %Z%n%K",
    "require": "ACSZ",
    "delivery_supported": true,
    "subdivisions": [...]
  }
}
```

#### Format Tokens (`fmt`)
- `%N`: Recipient Full Name
- `%O`: Organization / Company
- `%A`: Street Address (Address Line 1, Address Line 2, Landmark)
- `%C`: City / Locality / Town
- `%S`: Administrative Subdivision (State, Province, Emirate, Prefecture)
- `%Z`: Postal Code / PIN Code / ZIP Code
- `%K`: Country Name
- `%n`: Newline separator

### 2.2 Dataset Maintenance & Non-Deployment Updates
- **Automatic Runtime Invalidation**: `AddressMetadata.dataset` checks `File.mtime` on `config/address_metadata.json`. Any hotfile edit, volume-mounted update, or administrative sync is immediately picked up on the very next web request without requiring Rails restarts or code deployments.
- **Completeness & Graceful Fallback**:
  - Serviceable countries (currently India `IN`) have 100% complete ISO 3166-2 administrative subdivisions (all 28 states and 8 union territories).
  - For international destinations, `AddressValidator` enforces subdivision presence when required, but explicitly permits freeform entry if a customer's specific locality or region is unlisted. This guarantees that customer checkout is never blocked by incomplete regional datasets.

---

## 3. Address Intelligence Subsystem (`AddressIntelligence`)

```
                        ┌──────────────────────────────────────────────┐
                        │              Customer Checkout               │
                        │         (Address Entry & Autocomplete)       │
                        └──────────────────────┬───────────────────────┘
                                               │
                                               ▼
                        ┌──────────────────────────────────────────────┐
                        │             AddressIntelligence              │
                        │               (Orchestrator)                 │
                        └──────────────────────┬───────────────────────┘
                                               │
               ┌───────────────────────────────┼───────────────────────────────┐
               ▼                               ▼                               ▼
     ┌───────────────────┐           ┌───────────────────┐           ┌───────────────────┐
     │   MockProvider    │           │  GoogleAddress-   │           │  AmazonLocation   │
     │  (100% Offline,   │           │    Validation     │           │ (AWS Place Index, │
     │ No fake geocodes) │           │ (Rooftop & CASS)  │           │   Esri / HERE)    │
     └───────────────────┘           └───────────────────┘           └───────────────────┘
```

### 3.1 Provider Contract & Abstraction
All providers implement `AddressIntelligence::Provider`:
- `#validate_and_standardize(address_data)`: Returns `AddressIntelligence::Result` with verdict (`:confirmed`, `:heuristic_checked`, `:plausible`, `:unconfirmed`, `:unable_to_verify`), standardized fields, differences, and geocoding.
- `#autocomplete(query, country_code:, session_token:)`: Returns locality suggestions for input aids.
- `#geocode(address_data)`: Resolves real rooftop/interpolated coordinates. **Returns `nil` when verified geocoding is unavailable.**
- `#configured?`: Reports whether requisite credentials exist.

### 3.2 Evaluation of Address Intelligence Providers

| Provider | Global Coverage | Rooftop Geocoding | Autocomplete | India / Emerging Markets | Pricing / Free Tier | License / Terms | Carty Integration Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **MockProvider** | Built-in offline | **Disabled** (`nil` by default) | Top 20+ Metro Localities | High (Heuristic landmark extraction) | Free (Zero network cost) | Internal | **Default Active** |
| **Google Address Validation** | 200+ countries | Yes (High precision) | Places Autocomplete | Excellent | \$17 per 1,000 requests (\$200/mo credit) | Google Maps Platform TOS | **Adapter Implemented** (`ENV["GOOGLE_MAPS_API_KEY"]`) |
| **Amazon Location Service** | Global (Esri / HERE) | Yes (Index dependent) | Suggestions API | Good | \$0.50 per 1,000 requests (Free tier: 10,000/mo) | AWS Customer Agreement | **Adapter Implemented** (`AWS_LOCATION_PLACE_INDEX`) |
| **OSM Nominatim** | Global (Crowdsourced) | Medium (Interpolated) | Substring search | Moderate | Free public / Self-hosted cost | ODbL / OpenStreetMap | **Adapter Implemented** (`NOMINATIM_BASE_URL`) |

### 3.3 Strict Geocoding Boundaries
Postal-code centroids are not rooftop coordinates. A 3-digit PIN centroid in India covers an area of hundreds of square kilometers and can place an address 30 km away from its real location.
- In `MockProvider`, `geocode(address_data)` returns `nil` by default.
- If explicit offline testing requires simulated coordinates, `ENV["ENABLE_SIMULATED_GEOCODING"]=true` must be set, which explicitly tags the response with `simulated: true, verified: false, accuracy: "unverified_mock_centroid"` and a clear warning.
- `Result#verified_geocoded?` returns `false` unless verified coordinates from a live mapping provider are present.

### 3.4 Provider Failure Semantics & Authoritative Internal Rules
1. **Accurate Failure Verdict**: When an external API (Google, AWS, OSM) times out, encounters a network error, or is unconfigured, it returns `verdict: :unable_to_verify`. It **never** returns `:confirmed` or claims validation succeeded.
2. **Authoritative Internal Guards**: External address intelligence is strictly advisory. Carty's internal [`AddressValidator`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/app/services/address_validator.rb) and [`ShippingCalculator.serviceability`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/app/services/shipping_calculator.rb) have absolute authority:
   - External provider claims cannot override Carty's domestic delivery boundary (`supported_shipping_countries`).
   - External provider claims cannot override blacklisted or unserviceable PIN codes (e.g., `999999`).
   - In [`OrdersController#create`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/app/controllers/api/v1/orders_controller.rb), `ShippingCalculator.serviceability` is executed authoritatively; if it returns `serviceable: false`, the order is halted immediately before payment.

---

## 4. Address Handling & Preservation Strategy

### 4.1 Preserving Informal Addresses & Landmarks
In many global regions—particularly India, Southeast Asia, and Latin America—formal street numbers are frequently missing or unreliable. Couriers depend heavily on contextual descriptors:
- "Opposite City Hospital Gate 2"
- "Behind Forum Mall, 3rd Floor"
- "Near Water Tank, Green Lane"

Carty adopts a strict preservation policy:
1. **Heuristic Landmark Extraction**: If a customer writes "Flat 402, Sunshine Apts, Near Forum Mall" without filling the optional Landmark field, `MockProvider` extracts "Near Forum Mall" into the structured `landmark` attribute while preserving the original string.
2. **Never Overwrite with Blank**: Standardized outputs always merge missing provider fields with customer-entered values.
3. **Never Reject on Unmatched Street**: An address is only invalid if mandatory fields (full name, phone, city, state/subdivision, postal code) fail format rules. Unrecognized street names are accepted as `:plausible`.

### 4.2 Order Snapshot Immutability
Addresses saved in user profiles may change over time, but historical orders must remain legally and financially immutable. When an order is created, `Address#to_order_snapshot` generates:
```ruby
{
  "full_name" => "Abdul Rahman",
  "phone" => "9876543210",
  "address" => "123 MG Road, Flat 402",       # Combined string for legacy consumers
  "address_line_1" => "123 MG Road",         # Structured line 1
  "address_line_2" => "Flat 402",             # Structured line 2
  "landmark" => "Near Metro Pillar 54",       # Extracted / entered landmark
  "city" => "Bengaluru",
  "state" => "Karnataka",
  "postal_code" => "560001",
  "zip_code" => "560001",
  "country" => "IN"
}
```
**Empirical Immutability Guarantee**: `orders.shipping_address` is stored as a standalone text/JSON column on the `orders` record. Subsequent updates or deletions in the customer's address book have zero impact on previously placed orders.

---

## 5. Delivery Intelligence vs. Postal Address Validity

### 5.1 Decoupling Validity from Serviceability
- **Postal Validity** (`AddressValidator` & `AddressIntelligence`): Validates whether the address syntax, subdivision, and postal code conform to national postal standards.
- **Courier Serviceability** (`ShippingCalculator.serviceability`): Authoritatively checks whether shipping couriers currently serve that specific postal code or region for physical delivery dispatch.

### 5.2 Honest, Configurable Logistics Classification
Rather than claiming unbacked "1–2 day express delivery" for entire metropolitan areas without live carrier integrations, Carty implements evidence-based, configurable tiers:

1. **Standard Delivery (`:standard`)**:
   - Covers all serviceable domestic destinations.
   - Configurable transit timeline: `business_settings["standard_delivery_days"]` (defaults to `"3-5 business days"`).
   - Display: *"Standard Delivery (estimated 3–5 business days)"*.
2. **Remote / Special Area (`:remote`)**:
   - Designated remote zones requiring air/ferry transit (Andaman and Nicobar Islands, Ladakh, Lakshadweep).
   - Flat rate + remote surcharge.
   - Configurable transit timeline: `business_settings["remote_delivery_days"]` (defaults to `"5-8 business days"`).
   - Display: *"Remote Area Delivery (estimated 5–8 business days)"*.
3. **Unserviceable (`:unserviceable`)**:
   - Non-serviceable blacklist or unsupported international shipping destinations.
   - Blocks order placement before payment authorization.

---

## 6. Verification and Regression Summary

| Verification Area | Check / Command | Result |
| :--- | :--- | :--- |
| **Address Model Tests** | `bin/rails test test/models/address_test.rb` | **Passed** (6 runs, 45 assertions, 0 failures) |
| **Address Controller Tests** | `bin/rails test test/controllers/api/v1/addresses_controller_test.rb` | **Passed** (9 runs, 44 assertions, 0 failures) |
| **Orders Controller Tests** | `bin/rails test test/controllers/api/v1/orders_controller_test.rb` | **Passed** (43 runs, 161 assertions, 0 failures) |
| **Shipping Calculator Tests** | `bin/rails test test/services/shipping_calculator_test.rb` | **Passed** (6 runs, 28 assertions, 0 failures) |
| **Pricing Service Tests** | `bin/rails test test/services/pricing_service_test.rb` | **Passed** (8 runs, 34 assertions, 0 failures) |
| **Frontend Type Safety** | `npm run typecheck` | **Passed** (0 errors) |
| **Frontend Unit Suites** | `npm test -- --run` | **Passed** (178/178 tests, 46 suites) |
| **Order Snapshot Immutability** | Database mutation simulation test | **Verified** (`is_snapshot_immutable == true`) |
| **Mock Geocode Non-Leakage** | `AddressIntelligence.geocode` with mock provider | **Verified** (`geocode == nil`) |
| **Metadata Hot-Reloading** | `AddressMetadata.dataset` with mtime tracking | **Verified** (Updates reload without deployment) |
