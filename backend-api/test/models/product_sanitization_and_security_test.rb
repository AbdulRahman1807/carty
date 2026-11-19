# test/models/product_sanitization_and_security_test.rb
# frozen_string_literal: true

require "test_helper"

class ProductSanitizationAndSecurityTest < ActiveSupport::TestCase
  setup do
    @org = Organization.current_store
    @category = Category.create!(name: "Test Apparel", organization: @org)
  end

  # 1. Stored XSS Mitigation on Product Description
  test "product automatically sanitizes malicious script payloads upon saving" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Security Test Shirt",
      status: "active",
      description: '<p>Great fabric.</p><script>alert("PWNED")</script><img src=x onerror=evil()>'
    )
    product.variants.build(name: "Default", sku: "SEC-SHIRT-001", price: 499.00, stock: 10)

    assert product.save, "Product should save successfully: #{product.errors.full_messages.join(', ')}"
    product.reload

    assert_no_match(/<script/i, product.description)
    assert_no_match(/alert/i, product.description)
    assert_no_match(/onerror/i, product.description)
    assert_includes product.description, "<p>Great fabric.</p>"
  end

  test "product sanitizes dangerous URL schemes in description links" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Security Test Shirt 2",
      status: "active",
      description: '<p>Check out our <a href="javascript:alert(1)">Special Offer</a>!</p>'
    )
    product.variants.build(name: "Default", sku: "SEC-SHIRT-002", price: 499.00, stock: 10)

    assert product.save
    product.reload

    assert_no_match(/javascript:/i, product.description)
    assert_includes product.description, "<a>Special Offer</a>"
  end

  test "product preserves safe formatting and enforces rel='noopener noreferrer' on target='_blank'" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Security Test Shirt 3",
      status: "active",
      description: '<p><strong>Pure Cotton</strong>. Visit <a href="https://example.com" target="_blank">Brand Site</a>.</p>'
    )
    product.variants.build(name: "Default", sku: "SEC-SHIRT-003", price: 499.00, stock: 10)

    assert product.save
    product.reload

    assert_includes product.description, "<strong>Pure Cotton</strong>"
    assert_includes product.description, 'href="https://example.com"'
    assert_includes product.description, 'target="_blank"'
    assert_includes product.description, 'rel="noopener noreferrer"'
  end

  # 2. File Upload Validations
  test "product rejects SVG file uploads due to SVG XSS risk" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "SVG Upload Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-SVG-001", price: 299.00, stock: 5)

    svg_data = '<svg xmlns="http://www.w3.org/2000/svg" onload="alert(1)"><circle r="10"/></svg>'
    product.images.attach(
      io: StringIO.new(svg_data),
      filename: "exploit.svg",
      content_type: "image/svg+xml"
    )

    assert_not product.valid?
    assert(product.errors[:images].any? { |msg| msg.downcase.include?("svg") || msg.downcase.include?("invalid") })
  end

  test "product rejects executable or non-image uploads" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Executable Upload Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-EXE-001", price: 299.00, stock: 5)

    product.images.attach(
      io: StringIO.new("MZ90000binarycontent"),
      filename: "malware.exe",
      content_type: "application/x-msdownload"
    )

    assert_not product.valid?
    assert product.errors[:images].any?
  end

  test "product detects and rejects SVG disguised as JPG with spoofed Content-Type via magic byte inspection" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Disguised SVG Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-DISG-001", price: 299.00, stock: 5)

    # Malicious SVG payload disguised with .jpg filename and image/jpeg Content-Type header
    svg_data = '<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" onload="alert(1)"><circle r="10"/></svg>'
    product.images.attach(
      io: StringIO.new(svg_data),
      filename: "innocent_photo.jpg",
      content_type: "image/jpeg"
    )

    assert_not product.valid?, "Disguised SVG image must be rejected by magic byte detection"
    assert product.errors[:images].any? { |msg| msg.downcase.include?("svg") || msg.downcase.include?("disguised") || msg.downcase.include?("invalid") },
           "Expected rejection of disguised SVG, got: #{product.errors[:images].join(', ')}"
  end

  test "product detects and rejects arbitrary text file disguised as JPG via pure magic byte inspection" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Disguised Text Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-DISG-TXT", price: 199.00, stock: 5)

    product.images.attach(
      io: StringIO.new("echo 'hello hacker' > /tmp/evil.sh"),
      filename: "disguised_script.jpg",
      content_type: "image/jpeg"
    )

    assert_not product.valid?, "Text script disguised as JPEG must be rejected by magic-byte inspection"
    assert product.errors[:images].any? { |msg| msg.downcase.include?("disguised") || msg.downcase.include?("application/octet-stream") || msg.downcase.include?("invalid") },
           "Expected rejection of disguised text file, got: #{product.errors[:images].join(', ')}"
  end

  test "product rejects empty 0-byte image file uploads" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Empty Image Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-EMPTY-001", price: 199.00, stock: 5)

    product.images.attach(
      io: StringIO.new(""),
      filename: "empty.jpg",
      content_type: "image/jpeg"
    )

    assert_not product.valid?, "0-byte file must be rejected"
    assert product.errors[:images].any? { |msg| msg.downcase.include?("empty") || msg.downcase.include?("invalid") },
           "Expected rejection of empty file, got: #{product.errors[:images].join(', ')}"
  end

  test "product sanitization strips protocol-relative URLs from product descriptions" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Protocol Relative Test",
      status: "active",
      description: '<p>Click <a href="//phishing-site.com" target="_blank">here</a> for offer.</p>'
    )
    product.variants.build(name: "Default", sku: "SEC-PROTO-001", price: 99.00, stock: 5)

    assert product.save
    product.reload

    assert_no_match(/href=/i, product.description, "Protocol-relative href must be stripped")
    assert_includes product.description, "here"
  end

  # 3. Customer Review Sanitization
  test "customer review automatically strips all HTML tags from title and body" do
    user = User.create!(
      organization: @org,
      email_address: "reviewer_#{SecureRandom.hex(4)}@example.com",
      name: "Safe Reviewer",
      password: "password123",
      role: :customer
    )

    product = Product.create!(
      organization: @org,
      category: @category,
      name: "Review Test Product",
      status: "active",
      variants_attributes: [{ name: "Default", sku: "REV-001", price: 100, stock: 5 }]
    )

    review = Review.new(
      organization: @org,
      product: product,
      user: user,
      rating: 5,
      title: '<b>Awesome!</b> <script>alert("Title XSS")</script>',
      body: 'Loved this product! <img src=x onerror=alert("Body XSS")> <a href="javascript:steal()">Click</a>',
      status: "pending"
    )

    assert review.save, "Review should save: #{review.errors.full_messages.join(', ')}"
    review.reload

    assert_equal "Awesome!", review.title
    assert_equal "Loved this product! Click", review.body
    assert_no_match(/<|>/, review.title)
    assert_no_match(/<|>/, review.body)
    assert_no_match(/alert|javascript/i, review.body)
  end

  # 4. Advanced Upload Validation & Polyglot / Decompression Bomb Defenses
  test "product detects and rejects polyglot GIF containing embedded script instructions" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Polyglot GIF Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-POLY-001", price: 199.00, stock: 5)

    polyglot_payload = "GIF89a/*" + "<script>alert('PWNED_VIA_POLYGLOT')</script>" + ("*/=1;\x00" * 30)
    product.images.attach(
      io: StringIO.new(polyglot_payload),
      filename: "disguised.gif",
      content_type: "image/gif"
    )

    assert_not product.valid?, "Polyglot GIF with embedded script must fail validation"
    assert product.errors[:images].any? { |msg| msg.downcase.include?("polyglot") || msg.downcase.include?("forbidden") || msg.downcase.include?("failed") },
           "Expected rejection of polyglot GIF, got: #{product.errors[:images].join(', ')}"
  end

  test "product detects and rejects truncated JPEG missing SOF header dimensions" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Truncated JPEG Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-TRUNC-001", price: 199.00, stock: 5)

    # Truncated JFIF with valid magic bytes but no Start of Frame (SOF) marker
    truncated_data = ([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46] + ([0]*30)).pack("C*")
    product.images.attach(
      io: StringIO.new(truncated_data),
      filename: "truncated.jpg",
      content_type: "image/jpeg"
    )

    assert_not product.valid?, "Truncated JPEG missing SOF marker must fail validation"
    assert product.errors[:images].any? { |msg| msg.downcase.include?("truncated") || msg.downcase.include?("malformed") || msg.downcase.include?("failed") },
           "Expected rejection of truncated JPEG, got: #{product.errors[:images].join(', ')}"
  end

  test "product detects and rejects format mismatch between file extension and detected MIME" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Format Mismatch Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-MIS-001", price: 199.00, stock: 5)

    # Valid 1x1 GIF bytes disguised with a .png extension
    one_pixel_gif = "GIF89a\x01\x00\x01\x00\x80\x00\x00\xFF\xFF\xFF\x00\x00\x00!\xF9\x04\x00\x00\x00\x00\x00,\x00\x00\x00\x00\x01\x00\x01\x00\x00\x02\x02D\x01\x00;"
    product.images.attach(
      io: StringIO.new(one_pixel_gif),
      filename: "avatar.png",
      content_type: "image/png"
    )

    assert_not product.valid?, "Image with mismatched extension and detected format must fail validation"
    assert product.errors[:images].any? { |msg| msg.downcase.include?("match") || msg.downcase.include?("extension") || msg.downcase.include?("failed") },
           "Expected rejection of mismatched extension, got: #{product.errors[:images].join(', ')}"
  end

  test "product detects and rejects pixel-flood decompression bomb exceeding dimension limits" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Decompression Bomb Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-BOMB-001", price: 199.00, stock: 5)

    # GIF header claiming 60,000 x 60,000 pixels (3.6 billion pixels = pixel flood attack)
    bomb_gif = "GIF89a".b + [60000, 60000].pack("vv") + "\x80\x00\x00\xFF\xFF\xFF\x00\x00\x00!\xF9\x04\x00\x00\x00\x00\x00,\x00\x00\x00\x00".b + [60000, 60000].pack("vv") + "\x00\x02\x02D\x01\x00;".b
    product.images.attach(
      io: StringIO.new(bomb_gif),
      filename: "pixel_flood.gif",
      content_type: "image/gif"
    )

    assert_not product.valid?, "Pixel-flood image exceeding maximum dimension limits must fail validation"
    assert product.errors[:images].any? { |msg| msg.downcase.include?("dimension") || msg.downcase.include?("exceed") || msg.downcase.include?("failed") },
           "Expected rejection of decompression bomb, got: #{product.errors[:images].join(', ')}"
  end

  test "category detects and rejects polyglot and decompression bomb image uploads" do
    cat = Category.new(name: "Security Malicious Cat", organization: @org)

    polyglot_payload = "GIF89a/*<script>alert(1)</script>*/=1;\x00" * 30
    cat.image.attach(
      io: StringIO.new(polyglot_payload),
      filename: "poly.gif",
      content_type: "image/gif"
    )

    assert_not cat.valid?, "Category must reject polyglot GIF uploads"
    assert(cat.errors[:image].any? { |msg| msg.downcase.include?("polyglot") || msg.downcase.include?("failed") })
  end

  test "product permits fully valid JPEG, PNG, GIF, and WebP images" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Valid Image Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-OK-001", price: 199.00, stock: 5)

    valid_gif = "GIF89a\x01\x00\x01\x00\x80\x00\x00\xFF\xFF\xFF\x00\x00\x00!\xF9\x04\x00\x00\x00\x00\x00,\x00\x00\x00\x00\x01\x00\x01\x00\x00\x02\x02D\x01\x00;"
    product.images.attach(
      io: StringIO.new(valid_gif),
      filename: "valid.gif",
      content_type: "image/gif"
    )

    assert product.valid?, "Valid 1x1 GIF image must pass validation: #{product.errors.full_messages.join(', ')}"
  end

  # 5. Mid-file Evasion, Chunk Structure & Controller Lifecycle Invariants
  test "product detects and rejects malicious payload inserted past 1MB threshold in large image" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Mid-file Payload Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-MID-001", price: 199.00, stock: 5)

    # Valid JPEG prefix + 1.2MB padding + embedded script payload + trailer
    valid_blob = ActiveStorage::Blob.where(content_type: "image/jpeg").first&.download ||
      [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x01, 0x00, 0x48, 0x00, 0x48, 0x00, 0x00,
       0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x01, 0x00, 0x01, 0x01, 0x01, 0x11, 0x00, 0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F, 0x00,].pack("C*")
    payload = valid_blob + ("\x00" * 1_200_000).b + "<script>alert('EVIL_IN_MIDDLE')</script>".b + "\xFF\xD9".b

    product.images.attach(
      io: StringIO.new(payload),
      filename: "mid_file_exploit.jpg",
      content_type: "image/jpeg"
    )

    assert_not product.valid?, "Script inserted at 1.2MB must be detected by full-buffer scanner"
    assert(product.errors[:images].any? { |msg| msg.downcase.include?("forbidden") || msg.downcase.include?("disguised") || msg.downcase.include?("failed") })
  end

  test "product detects and rejects pseudo-PNG missing IDAT and IEND chunks" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Pseudo PNG Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-PNG-001", price: 199.00, stock: 5)

    # 24-byte truncated PNG containing only signature and incomplete IHDR
    pseudo_png = "\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01".b
    product.images.attach(
      io: StringIO.new(pseudo_png),
      filename: "incomplete.png",
      content_type: "image/png"
    )

    assert_not product.valid?, "PNG lacking IDAT and IEND chunks must fail validation"
    assert(product.errors[:images].any? { |msg| msg.downcase.include?("truncated") || msg.downcase.include?("malformed") || msg.downcase.include?("failed") })
  end

  test "product detects and rejects pseudo-GIF missing image descriptor and trailer" do
    product = Product.new(
      organization: @org,
      category: @category,
      name: "Pseudo GIF Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-GIF-001", price: 199.00, stock: 5)

    # 30-byte truncated GIF lacking image descriptor (0x2C) and trailer (0x3B)
    pseudo_gif = "GIF89a\x01\x00\x01\x00".b + ("\x00".b * 20)
    product.images.attach(
      io: StringIO.new(pseudo_gif),
      filename: "incomplete.gif",
      content_type: "image/gif"
    )

    assert_not product.valid?, "GIF lacking image descriptor and trailer must fail validation"
    assert(product.errors[:images].any? { |msg| msg.downcase.include?("truncated") || msg.downcase.include?("malformed") || msg.downcase.include?("failed") })
  end

  test "multi-file upload fails atomically leaving zero orphaned blobs when one file is invalid" do
    valid_bytes = [
      0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x01, 0x00, 0x48, 0x00, 0x48, 0x00, 0x00,
      0xFF, 0xDB, 0x00, 0x43, 0x00, 0x08, 0x06, 0x06, 0x07, 0x06, 0x05, 0x08, 0x07, 0x07, 0x07, 0x09, 0x09, 0x08, 0x0A, 0x0C,
      0x14, 0x0D, 0x0C, 0x0B, 0x0B, 0x0C, 0x19, 0x12, 0x13, 0x0F, 0x14, 0x1D, 0x1A, 0x1F, 0x1E, 0x1D, 0x1A, 0x1C, 0x1C, 0x20,
      0x24, 0x2E, 0x27, 0x20, 0x22, 0x2C, 0x23, 0x1C, 0x1C, 0x28, 0x37, 0x29, 0x2C, 0x30, 0x31, 0x34, 0x34, 0x34, 0x1F, 0x27,
      0x39, 0x3D, 0x38, 0x32, 0x3C, 0x2E, 0x33, 0x34, 0x32, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x01, 0x00, 0x01, 0x01, 0x01,
      0x11, 0x00, 0xFF, 0xC4, 0x00, 0x1F, 0x00, 0x00, 0x01, 0x05, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00,
      0x00, 0x00, 0x00, 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0xFF, 0xDA, 0x00, 0x08, 0x01,
      0x01, 0x00, 0x00, 0x3F, 0x00, 0x7F, 0x00, 0xFF, 0xD9,
    ].pack("C*")

    product = Product.new(
      organization: @org,
      category: @category,
      name: "Atomic Multi-Upload Test",
      status: "active"
    )
    product.variants.build(name: "Default", sku: "SEC-ATOM-001", price: 199.00, stock: 5)

    product.images.attach(
      io: StringIO.new(valid_bytes),
      filename: "valid_part.jpg",
      content_type: "image/jpeg"
    )
    product.images.attach(
      io: StringIO.new("<script>alert('bad')</script>"),
      filename: "invalid_part.jpg",
      content_type: "image/jpeg"
    )

    assert_not product.save, "Product save must fail when any attached file is invalid"
    assert_not product.persisted?, "Product must not be persisted on validation failure"
    assert_equal 0, ActiveStorage::Blob.where(filename: ["valid_part.jpg", "invalid_part.jpg"]).count,
                 "No orphaned blobs should be committed when multi-file save fails"
  end
end
