require "test_helper"

class McpServer::ToolContractTest < ActiveSupport::TestCase
  test "every tool class is in McpServer::TOOLS, once" do
    defined = McpServer::Tools.constants.map { |name| McpServer::Tools.const_get(name) }

    assert_equal defined.sort_by(&:name), McpServer::TOOLS.sort_by(&:name)
    assert_equal McpServer::TOOLS.size, McpServer::TOOLS.map(&:tool_name).uniq.size
  end

  test "every tool has a title, a description and explicit safety hints" do
    McpServer::TOOLS.each do |tool|
      assert tool.title.present?, "#{tool} has no title"
      assert tool.description.present?, "#{tool} has no description"
      assert tool.annotations, "#{tool} sets no annotations"
    end
  end

  test "a tool that leaves out read_only_hint or destructive_hint does not load" do
    error = assert_raises(ArgumentError) { Class.new(McpServer::Tool) { annotations read_only_hint: true } }

    assert_match "must set read_only_hint and destructive_hint", error.message
  end
end
