# Reads structured data out of a PDF with one forced tool call. The caller
# supplies the tool's JSON schema and instructions; this class only handles the
# request, the usage record and pulling the tool input back out.
class Provider::Anthropic::DocumentExtractor
  MAX_PDF_BYTES = 32 * 1024 * 1024

  attr_reader :client, :model, :pdf_content, :tool_name, :schema, :instructions, :family, :max_tokens

  def initialize(client:, model:, pdf_content:, tool_name:, schema:, instructions:, family: nil, max_tokens: 4096)
    @client = client
    @model = model
    @pdf_content = pdf_content
    @tool_name = tool_name
    @schema = schema
    @instructions = instructions
    @family = family
    @max_tokens = max_tokens
  end

  def extract
    raise Provider::Anthropic::Error, "PDF content is required" if pdf_content.blank?
    raise Provider::Anthropic::Error, "PDF exceeds Anthropic's 32 MB limit" if pdf_content.bytesize > MAX_PDF_BYTES

    response = client.messages.create(
      model: model,
      max_tokens: max_tokens,
      system: instructions,
      messages: [ { role: "user", content: user_content } ],
      tools: [ { name: tool_name, description: "Return the data read from the document.", input_schema: schema } ],
      tool_choice: { type: "tool", name: tool_name }
    )

    tool_use = Array(response.content).find { |block| block_type(block) == :tool_use }
    raise Provider::Anthropic::Error, "Model did not invoke #{tool_name}" unless tool_use

    input = block_input(tool_use)
    input = JSON.parse(input) if input.is_a?(String)
    record_usage(response.usage, metadata: { pdf_size: pdf_content.bytesize })
    input.deep_stringify_keys
  rescue => e
    record_usage(nil, error: e, metadata: { pdf_size: pdf_content&.bytesize })
    raise
  end

  private
    def user_content
      [
        { type: "document", source: { type: "base64", media_type: "application/pdf", data: Base64.strict_encode64(pdf_content) } },
        { type: "text", text: "Read this document and return the result via the #{tool_name} tool." }
      ]
    end

    def block_type(block)
      raw = block.respond_to?(:type) ? block.type : block[:type] || block["type"]
      raw&.to_sym
    end

    def block_input(block)
      block.respond_to?(:input) ? block.input : block[:input] || block["input"]
    end

    def record_usage(usage, error: nil, metadata: {})
      return unless family

      if error
        family.llm_usages.create!(
          provider: "anthropic",
          model: model,
          operation: tool_name,
          prompt_tokens: 0,
          completion_tokens: 0,
          total_tokens: 0,
          metadata: metadata.merge(error: error.message.to_s.truncate(250))
        )
        return
      end

      return unless usage

      input_tokens = (usage.respond_to?(:input_tokens) ? usage.input_tokens : usage["input_tokens"]).to_i
      output_tokens = (usage.respond_to?(:output_tokens) ? usage.output_tokens : usage["output_tokens"]).to_i
      family.llm_usages.create!(
        provider: "anthropic",
        model: model,
        operation: tool_name,
        prompt_tokens: input_tokens,
        completion_tokens: output_tokens,
        total_tokens: input_tokens + output_tokens,
        estimated_cost: LlmUsage.calculate_cost(model: model, prompt_tokens: input_tokens, completion_tokens: output_tokens),
        metadata: metadata
      )
    rescue => e
      Rails.logger.warn("DocumentExtractor: failed to record usage: #{e.message}")
    end
end
