using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

using ModelContextProtocol;
using ModelContextProtocol.Protocol;

namespace DotNetRepoInspector.Mcp;

internal static class McpToolResults
{
    public const string SchemaVersion = "1.0";

    public static CallToolResult Success(JsonNode data) =>
        Create(
            new JsonObject
            {
                ["mcpSchemaVersion"] = SchemaVersion,
                ["ok"] = true,
                ["data"] = data,
                ["error"] = null
            },
            isError: false);

    public static CallToolResult Error(string code, string message) =>
        Create(
            new JsonObject
            {
                ["mcpSchemaVersion"] = SchemaVersion,
                ["ok"] = false,
                ["data"] = null,
                ["error"] = new JsonObject
                {
                    ["code"] = code,
                    ["message"] = message,
                    ["details"] = new JsonObject()
                }
            },
            isError: true);

    // Keep the inspection contract independent of MCP SDK serializer defaults.
    private static readonly JsonSerializerOptions _toolDataJsonOptions = new(McpJsonUtilities.DefaultOptions)
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull
    };

    public static JsonNode SerializeToNode<T>(T value) =>
        JsonSerializer.SerializeToNode(value, _toolDataJsonOptions)!;

    private static CallToolResult Create(JsonNode response, bool isError)
    {
        var json = response.ToJsonString(new JsonSerializerOptions
        {
            WriteIndented = false
        });

        if (!isError &&
            Encoding.UTF8.GetByteCount(json) > McpSecurityLimits.MaxToolResultUtf8Bytes)
        {
            return Error(
                "result_too_large",
                "The tool result exceeds the supported response size limit.");
        }

        return new CallToolResult
        {
            IsError = isError,
            StructuredContent = JsonSerializer.SerializeToElement(response),
            Content =
            [
                new TextContentBlock
                {
                    Text = json
                }
            ]
        };
    }
}
