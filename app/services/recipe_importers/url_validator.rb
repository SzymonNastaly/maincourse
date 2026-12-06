require "ipaddr"
require "resolv"

module RecipeImporters
  # Validates URLs before fetching to prevent SSRF attacks
  # Blocks private IPs, localhost, and suspicious URLs
  class UrlValidator
    Result = Data.define(:success?, :error, :resolved_ip) do
      def initialize(*args, **kwargs)
        if args.empty?
          super(resolved_ip: nil, **kwargs)
        else
          args << nil while args.length < 3
          super(*args)
        end
      end
    end

    class BlockedRedirect < Faraday::Error; end

    # A follow_redirects callback, which Faraday runs before requesting each hop.
    REJECT_UNSAFE_REDIRECT = lambda do |_response_env, redirect_env|
      validation = new(redirect_env.url.to_s).validate
      raise BlockedRedirect, validation.error unless validation.success?
    end

    ALLOWED_SCHEMES = %w[http https].freeze
    ALLOWED_PORTS = [ 80, 443 ].freeze

    BLOCKED_HOSTNAME_PATTERNS = [
      /\Alocalhost\z/i,
      /\.local\z/i,
      /\.internal\z/i,
      /\.localhost\z/i
    ].freeze

    PRIVATE_IP_RANGES = [
      IPAddr.new("0.0.0.0/8"),        # Current network / unspecified IPv4
      IPAddr.new("127.0.0.0/8"),      # Loopback
      IPAddr.new("10.0.0.0/8"),       # Private class A
      IPAddr.new("172.16.0.0/12"),    # Private class B
      IPAddr.new("192.168.0.0/16"),   # Private class C
      IPAddr.new("100.64.0.0/10"),    # Carrier-grade NAT
      IPAddr.new("169.254.0.0/16"),   # Link-local IPv4
      IPAddr.new("192.0.0.0/24"),     # IETF Protocol Assignments
      IPAddr.new("198.18.0.0/15"),    # Benchmarking
      IPAddr.new("224.0.0.0/4"),      # Multicast IPv4
      IPAddr.new("240.0.0.0/4"),      # Reserved IPv4
      IPAddr.new("::/128"),           # Unspecified IPv6
      IPAddr.new("::1/128"),          # IPv6 loopback
      IPAddr.new("fc00::/7"),         # Unique local IPv6
      IPAddr.new("fe80::/10"),        # Link-local IPv6
      IPAddr.new("fec0::/10"),        # Site-local IPv6
      IPAddr.new("ff00::/8"),         # Multicast IPv6
      IPAddr.new("64:ff9b::/96"),     # NAT64 well-known prefix
      IPAddr.new("64:ff9b:1::/48"),   # NAT64 local-use prefix
      IPAddr.new("2002::/16"),        # 6to4
      IPAddr.new("2001::/32"),        # Teredo
      IPAddr.new("100::/64")          # Discard-only IPv6
    ].freeze

    def self.sanitize_for_log(url)
      return "[blank URL]" if url.blank?

      uri = URI.parse(url.to_s)
      uri.user = nil
      uri.password = nil
      uri.query = nil
      uri.fragment = nil
      uri.to_s
    rescue URI::InvalidURIError
      "[invalid URL]"
    end

    def initialize(url, resolver: Resolv)
      @url = url
      @resolver = resolver
    end

    def validate
      return failure("URL cannot be blank") if @url.blank?

      uri = parse_uri
      return failure("Invalid URL format") unless uri

      return failure("Only http and https URLs are allowed") unless valid_scheme?(uri)
      host = uri.hostname
      return failure("URL must have a valid host") if host.blank?

      normalized_host = host.sub(/\.+\z/, "")
      return failure("URL must have a valid host") if normalized_host.blank?
      return failure("URLs with username or password are not allowed") if has_userinfo?(uri)
      return failure("Port #{uri.port} is not allowed") unless valid_port?(uri)
      return failure("This hostname is not allowed") if blocked_hostname?(normalized_host)

      resolved_ips = @resolver.getaddresses(normalized_host)
      return failure("Could not resolve hostname") if resolved_ips.empty?

      parsed_ips = parse_and_check_ips(resolved_ips)
      return failure("URLs pointing to private or internal addresses are not allowed") unless parsed_ips

      pinned_ip = (parsed_ips.find(&:ipv4?) || parsed_ips.first).to_s
      success(pinned_ip)
    end

    private

    def parse_uri
      URI.parse(@url)
    rescue URI::InvalidURIError
      nil
    end

    def valid_scheme?(uri)
      ALLOWED_SCHEMES.include?(uri.scheme&.downcase)
    end

    def has_userinfo?(uri)
      uri.userinfo.present? || uri.user.present? || uri.password.present?
    end

    def valid_port?(uri)
      port = uri.port
      return true if port.nil?

      ALLOWED_PORTS.include?(port)
    end

    def blocked_hostname?(host)
      BLOCKED_HOSTNAME_PATTERNS.any? { |pattern| pattern.match?(host) }
    end

    def parse_and_check_ips(ip_strings)
      ip_strings.map do |ip_string|
        ip = IPAddr.new(ip_string).native
        return nil if PRIVATE_IP_RANGES.any? { |range| range.include?(ip) }

        ip
      end
    rescue IPAddr::InvalidAddressError
      nil
    end

    def success(resolved_ip)
      Result.new(success?: true, error: nil, resolved_ip: resolved_ip)
    end

    def failure(message)
      Result.new(success?: false, error: message, resolved_ip: nil)
    end
  end
end
