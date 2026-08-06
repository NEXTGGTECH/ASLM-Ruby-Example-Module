# frozen_string_literal: true

require "json"

module Services
  # The numbered example catalog and its Downloads Bridge v1 dispatcher.
  module DownloadsBridge
    PROTOCOL_VERSION = 1
    CATEGORY_ID = "example-catalog"
    MANIFEST_PATH = File.expand_path("../ASLM_Module.json", __dir__)

    FILTERS = [
      { "key" => "with-tags", "title" => "With tags", "kind" => "capability", "sortOrder" => 1 },
      { "key" => "with-variants", "title" => "With variants", "kind" => "capability", "sortOrder" => 2 }
    ].freeze

    # ASLM resolves these names within the response that contains the details or tags.
    FIELD_RESOURCES = {
      "colors" => { "accent" => "#36558F" },
      "icons" => { "module" => { "path" => "icon.png" } }
    }.freeze

    module_function

    # Reference catalog

    # Build a compact list row and keep individual variants and information blocks in the detail response.
    def catalog_entry(number, metadata = {}, variants: [], default_variant_index: 0, blocks: [])
      key = "aslm-ruby-example:#{number}"
      detail = { "resourceKey" => key, "title" => "Example #{number}" }.merge(metadata)
      item = detail.merge("sortOrder" => number)

      # The list advertises the count and default key. Only describe_item sends the individual choices.
      unless variants.empty?
        variant_rows = variants.map.with_index(1) do |variant, index|
          variant.merge("resourceKey" => "#{key}:variant-#{index}", "sortOrder" => index)
        end
        default_key = variant_rows.fetch(default_variant_index).fetch("resourceKey")
        item.merge!("variantCount" => variant_rows.length, "defaultVariantResourceKey" => default_key)
        detail.merge!("defaultVariantResourceKey" => default_key, "variants" => variant_rows)
      end

      detail["blocks"] = blocks unless blocks.empty?
      [item, detail]
    end
    private_class_method :catalog_entry

    CATALOG = [
      catalog_entry(
        1,
        {
          "summary" => "Example with metadata and download variants",
          "provider" => "NEXTGGTECH",
          "version" => "1.0",
          "homepageUrl" => "https://github.com/NEXTGGTECH/ASLM-Ruby-Example-Module",
          "details" => [
            { "text" => "Catalog detail", "icon" => "module", "showInCatalog" => true },
            { "text" => "Detail panel only" }
          ],
          "tags" => [{
            "text" => "Example tag",
            "icon" => "module",
            "backgroundColor" => "accent",
            "textColor" => "#FFFFFF",
            "showInCatalog" => true
          }]
        },
        variants: [
          { "title" => "Variant 1" },
          { "title" => "Variant 2", "summary" => "Example default" },
          { "title" => "Variant 3", "size" => 2048, "hasSize" => true }
        ],
        default_variant_index: 1,
        blocks: [
          { "id" => "note", "title" => "Example note", "format" => "text", "content" => "Example text" },
          { "id" => "markdown", "title" => "Markdown", "format" => "markdown", "content" => "- Example item",
            "sortOrder" => 1 }
        ]
      ),
      catalog_entry(2, variants: [{ "title" => "Variant 1", "size" => 1024, "hasSize" => true },
                                  { "title" => "Variant 2" }]),
      catalog_entry(3),
      catalog_entry(4, { "details" => [
        { "icon" => "module" },
        { "text" => "Text detail", "showInCatalog" => true }
      ] }),
      catalog_entry(5, { "tags" => [
        { "icon" => "module", "showInCatalog" => true },
        { "text" => "Text tag" }
      ] }),
      catalog_entry(6, variants: [{ "title" => "Variant 1" }]),
      catalog_entry(7, blocks: [
        { "id" => "html", "title" => "HTML", "format" => "html", "content" => "<p>Example text</p>" }
      ]),
      catalog_entry(8),
      catalog_entry(9),
      catalog_entry(10)
    ].freeze

    # Bridge operations

    # Return the protocol envelope with the fields for one operation.
    def response(fields)
      { "protocolVersion" => PROTOCOL_VERSION, "success" => !fields.key?("error") }.merge(fields)
    end
    private_class_method :response

    # Apply the title search and both filters, keeping the controls available even for an empty result.
    def list_items(request)
      query = request["queryText"].to_s.strip.downcase
      selected = Array(request["filters"])
      items = CATALOG.filter_map do |item, _detail|
        next unless item.fetch("title").downcase.include?(query)
        next if selected.include?("with-tags") && !item.key?("tags")
        next if selected.include?("with-variants") && !item.key?("variantCount")

        item
      end
      filters = FILTERS.map { |option| option.merge("selected" => selected.include?(option.fetch("key"))) }
      fields = { "items" => items, "filters" => filters }
      fields["resources"] = FIELD_RESOURCES if items.any? { |item| item.key?("tags") || item.key?("details") }
      response(fields)
    end
    private_class_method :list_items

    # Answer one ASLM request using the numbered catalog.
    def dispatch(request)
      operation = request["operation"].to_s.strip.downcase
      if operation == "list_categories"
        manifest = JSON.parse(File.read(MANIFEST_PATH, encoding: Encoding::UTF_8))
        return response("categories" => manifest.fetch("downloadsBridge").fetch("categories"))
      end

      category_id = request["categoryId"].to_s.strip
      if !category_id.empty? && category_id != CATEGORY_ID
        return response("error" => "Unknown categoryId: '#{category_id}'")
      end
      return list_items(request) if operation == "list_items"

      # Describe catalog items by item key and resolve installations by item or variant key.
      resource_key = request["resourceKey"].to_s.strip
      case operation
      when "describe_item"
        entry = CATALOG.find { |item, _detail| item.fetch("resourceKey") == resource_key }
        if entry
          detail = entry.last
          fields = { "itemDetail" => detail }
          fields["resources"] = FIELD_RESOURCES if detail.key?("tags") || detail.key?("details")
          return response(fields)
        end
      when "resolve_install", "resolve_uninstall"
        found = CATALOG.any? do |_item, detail|
          detail.fetch("resourceKey") == resource_key ||
            detail.fetch("variants", []).any? { |variant| variant.fetch("resourceKey") == resource_key }
        end
        if found
          action = operation == "resolve_install" ? "install" : "uninstall"
          return response("error" => "Example entries have no files to #{action}.")
        end
      else
        return response("error" => "Unknown operation: '#{operation}'")
      end

      response("error" => "Unknown resourceKey: '#{resource_key}'")
    end

    # CLI entry point

    # Read one request and write a single JSON response, including for malformed input.
    def run_cli(input: $stdin, output: $stdout)
      request = JSON.parse(input.read.delete_prefix("\uFEFF"))
      result = request.is_a?(Hash) ? dispatch(request) : response("error" => "Expected a JSON object.")
      output.puts(JSON.generate(result))
      0
    rescue JSON::ParserError, SystemCallError, KeyError => error
      output.puts(JSON.generate(response("error" => error.message)))
      0
    end
  end
end
