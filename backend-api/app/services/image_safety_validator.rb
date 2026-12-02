# frozen_string_literal: true

class ImageSafetyValidator
  MAX_BYTES = 5.megabytes
  MIN_BYTES = 24
  MAX_DIMENSION = 8192
  MAX_PIXELS = 25_000_000

  ALLOWED_FORMATS = {
    "image/jpeg" => {
      extensions: %w[.jpg .jpeg],
      description: "JPEG",
    },
    "image/png" => {
      extensions: %w[.png],
      description: "PNG",
    },
    "image/gif" => {
      extensions: %w[.gif],
      description: "GIF",
    },
    "image/webp" => {
      extensions: %w[.webp],
      description: "WebP",
    },
    "image/avif" => {
      extensions: %w[.avif],
      description: "AVIF",
    },
  }.freeze

  # AVIF is an ISO media file: an "ftyp" box naming the brand "avif" (still image) or "avis"
  # (image sequence) as its major or a compatible brand.
  AVIF_BRANDS = %w[avif avis].freeze

  DANGEROUS_PATTERNS = [
    /<(?:script|svg|html|iframe|object|embed|applet|form|body|head|math)/i,
    /\b(?:javascript|vbscript):/i,
    /(?:<\?php|<\?=|<!DOCTYPE)/i,
    /(?:xmlns\s*=\s*['"]http:\/\/www\.w3\.org\/2000\/svg['"])/i,
  ].freeze

  class << self
    # scan_markup: false skips the search for markup and scripts, for bytes that will be
    # re-encoded before they're stored (see ImageUpload); every other check still runs.
    def validate(data, filename: nil, declared_type: nil, scan_markup: true)
      new(data, filename: filename, declared_type: declared_type, scan_markup: scan_markup).validate
    end
  end

  def initialize(data, filename: nil, declared_type: nil, scan_markup: true)
    @data = extract_binary_data(data)
    @filename = filename.to_s
    @declared_type = declared_type.to_s.strip.downcase.presence
    @scan_markup = scan_markup
  end

  def validate
    # 1. Size bounds check
    return failure("Image file is empty or unreadable.") if @data.blank?
    if @data.bytesize < MIN_BYTES
      return failure("Image file is too small or truncated (minimum #{MIN_BYTES} bytes required).")
    end
    if @data.bytesize > MAX_BYTES
      return failure("Image file exceeds maximum permitted size of 5MB.")
    end

    # 2. Strict Full-Buffer Polyglot & Script Inspection
    # Scans the entire file byte-stream (no truncated sample) to prevent evasion in large files or comments
    if @scan_markup && contains_dangerous_payload?(@data)
      if @data.to_s.downcase.include?("<svg") || @filename.downcase.end_with?(".svg")
        return failure("File contains forbidden SVG markup or script (invalid image format; SVG files are prohibited).")
      end
      return failure("File contains forbidden markup, script, or executable instructions (disguised or invalid file).")
    end

    # 3. Magic-byte signature detection (no client header trust)
    detected_mime = detect_signature(@data)
    if detected_mime.nil?
      return failure("File content is invalid and does not match any allowed image format (disguised file detected). Only JPEG, PNG, GIF, WebP and AVIF images are allowed (SVG and non-images are strictly prohibited).")
    end

    format_info = ALLOWED_FORMATS[detected_mime]

    # 4. Extension alignment
    if @filename.present?
      ext = File.extname(@filename).downcase
      if format_info[:extensions].exclude?(ext)
        return failure("File extension '#{ext}' does not match detected format '#{format_info[:description]}' (#{format_info[:extensions].join(', ')}).")
      end
    end

    # 5. Declared Content-Type alignment
    if @declared_type.present? && @declared_type != detected_mime
      return failure("Declared Content-Type '#{@declared_type}' does not match detected format '#{detected_mime}'.")
    end

    # 6. Deep Header Parsing & Dimension Verification (Decompression Bomb / Truncation Defense)
    dimensions = parse_dimensions(detected_mime, @data)
    if dimensions.nil?
      return failure("Malformed or truncated #{format_info[:description]} image; structural header metadata could not be decoded.")
    end

    width, height = dimensions
    if width < 1 || height < 1
      return failure("Image dimensions are invalid (#{width}x#{height}).")
    end

    if width > MAX_DIMENSION || height > MAX_DIMENSION
      return failure("Image dimensions (#{width}x#{height}) exceed maximum allowed dimension of #{MAX_DIMENSION}px.")
    end

    if (width * height) > MAX_PIXELS
      return failure("Image resolution (#{width}x#{height} = #{width * height} pixels) exceeds maximum allowed #{MAX_PIXELS} pixels (decompression bomb defense).")
    end

    success(detected_mime, width, height)
  end

  private

  def extract_binary_data(source)
    if source.is_a?(String)
      source.b
    elsif source.respond_to?(:read)
      source.rewind if source.respond_to?(:rewind)
      bytes = source.read
      source.rewind if source.respond_to?(:rewind)
      bytes&.b
    end
  end

  def contains_dangerous_payload?(bytes)
    return false if bytes.blank?
    # Inspect the full byte stream up to MAX_BYTES (5MB) to prevent insertion past arbitrary sample thresholds
    DANGEROUS_PATTERNS.any? { |pat| pat.match?(bytes) }
  end

  def detect_signature(bytes)
    # JPEG: FF D8 FF
    return "image/jpeg" if bytes.bytesize >= 3 && bytes[0..2] == "\xFF\xD8\xFF".b

    # PNG: 89 50 4E 47 0D 0A 1A 0A
    return "image/png" if bytes.bytesize >= 8 && bytes[0..7] == "\x89PNG\r\n\x1a\n".b

    # GIF: GIF87a or GIF89a
    if bytes.bytesize >= 6 && (bytes[0..5] == "GIF87a".b || bytes[0..5] == "GIF89a".b)
      return "image/gif"
    end

    # WebP: RIFF .... WEBP
    if bytes.bytesize >= 12 && bytes[0..3] == "RIFF".b && bytes[8..11] == "WEBP".b
      return "image/webp"
    end

    return "image/avif" if avif?(bytes)

    nil
  end

  def parse_dimensions(mime, data)
    case mime
    when "image/jpeg"
      parse_jpeg_dimensions(data)
    when "image/png"
      parse_png_dimensions(data)
    when "image/gif"
      parse_gif_dimensions(data)
    when "image/webp"
      parse_webp_dimensions(data)
    when "image/avif"
      parse_avif_dimensions(data)
    end
  end

  def parse_jpeg_dimensions(data)
    return nil if data.bytesize < 100 || data[0..1] != "\xFF\xD8".b

    # JPEG must contain an End of Image (EOI) marker (\xFF\xD9) within trailing bytes
    trailing_sample = data[-128..-1] || data
    return nil unless trailing_sample.include?("\xFF\xD9".b)

    pos = 2
    width = nil
    height = nil
    sof_markers = [0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF]

    while pos < data.bytesize - 1
      # Skip 0xFF fill bytes
      while pos < data.bytesize && data.getbyte(pos) == 0xFF
        pos += 1
      end
      return nil if pos >= data.bytesize

      marker = data.getbyte(pos)
      pos += 1

      # SOS (Start of Scan) or EOI terminates header metadata
      break if marker == 0xDA || marker == 0xD9

      # Standalone markers without length field: RST0-RST7 (0xD0-0xD7), TEM (0x01)
      next if (0xD0..0xD7).include?(marker) || marker == 0x01

      return nil if pos + 2 > data.bytesize
      len = data[pos..(pos + 1)].unpack1("n")
      return nil if len < 2 || pos + len > data.bytesize

      if sof_markers.include?(marker)
        return nil if len < 7
        height = data[(pos + 3)..(pos + 4)].unpack1("n")
        width = data[(pos + 5)..(pos + 6)].unpack1("n")
      end

      pos += len
    end

    width && height ? [width, height] : nil
  end

  def parse_png_dimensions(data)
    # Smallest valid PNG (1x1 transparent) is 67 bytes
    return nil if data.bytesize < 67 || data[0..7] != "\x89PNG\r\n\x1a\n".b

    pos = 8
    has_ihdr = false
    has_idat = false
    has_iend = false
    width = nil
    height = nil

    while pos + 8 <= data.bytesize
      chunk_len = data[pos..(pos + 3)].unpack1("N")
      chunk_type = data[(pos + 4)..(pos + 7)]

      # Chunk data + 4-byte CRC cannot exceed file boundary
      return nil if pos + 8 + chunk_len + 4 > data.bytesize

      if chunk_type == "IHDR".b
        return nil if has_ihdr || chunk_len != 13
        width = data[(pos + 8)..(pos + 11)].unpack1("N")
        height = data[(pos + 12)..(pos + 15)].unpack1("N")
        has_ihdr = true
      elsif chunk_type == "IDAT".b
        return nil unless has_ihdr
        has_idat = true
      elsif chunk_type == "IEND".b
        return nil unless has_ihdr && has_idat
        return nil if chunk_len != 0
        has_iend = true
        break
      end

      pos += 8 + chunk_len + 4
    end

    has_ihdr && has_idat && has_iend ? [width, height] : nil
  end

  def parse_gif_dimensions(data)
    # Smallest valid 1x1 GIF is 35 bytes
    return nil if data.bytesize < 35
    sig = data[0..5]
    return nil unless sig == "GIF87a".b || sig == "GIF89a".b

    width = data[6..7].unpack1("v")
    height = data[8..9].unpack1("v")

    # GIF must contain at least one Image Separator (0x2C) and terminate with trailer 0x3B (;)
    has_image_descriptor = data.include?("\x2C".b)
    trailing_sample = data[-16..-1] || data
    has_trailer = trailing_sample.include?("\x3B".b)

    return nil unless has_image_descriptor && has_trailer

    [width, height]
  end

  def parse_webp_dimensions(data)
    return nil if data.bytesize < 30 || data[0..3] != "RIFF".b || data[8..11] != "WEBP".b

    # RIFF container size check
    riff_size = data[4..7].unpack1("V")
    return nil if riff_size > data.bytesize + 8

    chunk = data[12..15]
    case chunk
    when "VP8 "
      return nil if data.bytesize < 30
      return nil unless data[23..25] == "\x9D\x01\x2A".b
      width = data[26..27].unpack1("v") & 0x3FFF
      height = data[28..29].unpack1("v") & 0x3FFF
      [width, height]
    when "VP8L"
      return nil if data.bytesize < 25
      return nil unless data.getbyte(20) == 0x2F
      # Lossless WebP: 14-bit width and height minus one, packed little-endian after the signature.
      bytes = data[21..24].bytes
      width = 1 + (((bytes[1] & 0x3F) << 8) | bytes[0])
      height = 1 + (((bytes[3] & 0x0F) << 10) | (bytes[2] << 2) | ((bytes[1] & 0xC0) >> 6))
      [width, height]
    when "VP8X"
      return nil if data.bytesize < 30
      width = 1 + (data.getbyte(24) | (data.getbyte(25) << 8) | (data.getbyte(26) << 16))
      height = 1 + (data.getbyte(27) | (data.getbyte(28) << 8) | (data.getbyte(29) << 16))
      [width, height]
    end
  end

  def avif?(bytes)
    return false if bytes.bytesize < 16 || bytes[4..7] != "ftyp".b

    box_size = bytes[0..3].unpack1("N")
    return false if box_size < 16 || box_size > bytes.bytesize

    # Major brand at 8..11, then the minor version, then compatible brands to the end of the box.
    brands = [bytes[8..11]] + bytes[16...box_size].scan(/.{4}/mn)
    brands.any? { |brand| AVIF_BRANDS.include?(brand) }
  end

  # Each image item's size is in an "ispe" property: version and flags (4 bytes), then the width
  # and height (4 bytes each). A file can hold several (the image, its alpha plane, a thumbnail,
  # the tiles of a grid); the largest of each is checked so nothing bigger slips past the limits.
  def parse_avif_dimensions(data)
    sizes = []
    offset = 0
    while (found = data.index("ispe".b, offset))
      offset = found + 4
      next if found + 16 > data.bytesize

      sizes << data[(found + 8)..(found + 15)].unpack("NN")
    end
    return nil if sizes.empty?

    [sizes.map(&:first).max, sizes.map(&:last).max]
  end

  def success(mime, width, height)
    {
      valid: true,
      mime_type: mime,
      width: width,
      height: height,
    }
  end

  def failure(error_message)
    {
      valid: false,
      error: error_message,
    }
  end
end
