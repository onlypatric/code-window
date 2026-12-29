import Foundation
import Testing
@testable import Workspace

struct OpenAPITests {
    private let text = """
    {
      "openapi": "3.1.0",
      "info": { "title": "Shop", "version": "1" },
      "servers": [{ "url": "http://localhost:{port}/v1", "variables": { "port": { "default": "8000" } } }],
      "paths": {
        "/items/{id}": {
          "parameters": [{ "name": "id", "in": "path", "required": true, "schema": { "type": "integer" } }],
          "get": { "operationId": "getItem", "parameters": [{ "name": "full", "in": "query", "schema": { "type": "boolean", "default": true } }] },
          "put": { "requestBody": { "content": { "application/json": { "schema": { "$ref": "#/components/schemas/Item" } } } } }
        }
      },
      "components": { "schemas": { "Item": { "type": "object", "properties": {
        "id": { "type": "integer", "readOnly": true }, "name": { "type": "string" }, "parent": { "$ref": "#/components/schemas/Item" }
      } } } }
    }
    """

    @Test func readsOperationsAndSamplesBodies() throws {
        #expect(OpenAPI.isSchema(text))
        #expect(OpenAPI.isSchema("openapi: 3.0.0\npaths: {}"))
        #expect(!OpenAPI.isSchema("{\"name\": \"x\"}"))
        let api = try OpenAPI(json: Data(text.utf8))
        #expect(api.server == "http://localhost:8000/v1")
        #expect(api.operations.map(\.id) == ["GET /items/{id}", "PUT /items/{id}"])
        #expect(api.operations[0].parameters.map(\.id) == ["query full", "path id"])
        #expect(api.operations[0].parameters[0].example == "true")
        // Recursion stops, and fields only the server writes are left out.
        #expect(api.operations[1].body.contains("\"name\" : \"string\""))
        #expect(!api.operations[1].body.contains("\"id\""))
    }

    @Test func buildsRequestsAndReferences() throws {
        let get = try OpenAPI(json: Data(text.utf8)).operations[0]
        let request = try OpenAPI.request(get, server: "localhost:8000/v1/", values: ["path id": "a/b", "query full": "true"], body: "", authorization: "abc")
        #expect(request.url?.absoluteString == "http://localhost:8000/v1/items/a%2Fb?full=true")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        #expect(throws: OpenAPI.Failure.self) { try OpenAPI.request(get, server: "x", values: [:], body: "", authorization: "") }
        let line = OpenAPI.line(of: get, in: text)
        #expect(line == 8)
        #expect(OpenAPI.reference(get, schema: "api.json", line: line) == "Endpoint `GET /items/{id}` (operationId `getItem`) in the OpenAPI schema `api.json:8`: ")
    }
}
