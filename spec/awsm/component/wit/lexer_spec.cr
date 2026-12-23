require "../../../spec_helper"

describe "Awsm::Component::WIT::Lexer" do
  describe "#tokenize" do
    it "tokenizes keywords" do
      lexer = Awsm::Component::WIT::Lexer.new("interface world type record")
      tokens = lexer.tokenize

      tokens[0].type.should eq(Awsm::Component::WIT::TokenType::Interface)
      tokens[1].type.should eq(Awsm::Component::WIT::TokenType::World)
      tokens[2].type.should eq(Awsm::Component::WIT::TokenType::Type)
      tokens[3].type.should eq(Awsm::Component::WIT::TokenType::Record)
    end

    it "tokenizes primitive types" do
      lexer = Awsm::Component::WIT::Lexer.new("u32 s64 f32 bool char string")
      tokens = lexer.tokenize

      tokens[0].type.should eq(Awsm::Component::WIT::TokenType::U32)
      tokens[1].type.should eq(Awsm::Component::WIT::TokenType::S64)
      tokens[2].type.should eq(Awsm::Component::WIT::TokenType::F32)
      tokens[3].type.should eq(Awsm::Component::WIT::TokenType::Bool)
      tokens[4].type.should eq(Awsm::Component::WIT::TokenType::Char)
      tokens[5].type.should eq(Awsm::Component::WIT::TokenType::String)
    end

    it "tokenizes identifiers" do
      lexer = Awsm::Component::WIT::Lexer.new("my-type hello-world foo")
      tokens = lexer.tokenize

      tokens[0].type.should eq(Awsm::Component::WIT::TokenType::Identifier)
      tokens[0].value.should eq("my-type")
      tokens[1].type.should eq(Awsm::Component::WIT::TokenType::Identifier)
      tokens[1].value.should eq("hello-world")
      tokens[2].type.should eq(Awsm::Component::WIT::TokenType::Identifier)
      tokens[2].value.should eq("foo")
    end

    it "tokenizes symbols" do
      lexer = Awsm::Component::WIT::Lexer.new(": ; , = -> { } ( ) < >")
      tokens = lexer.tokenize

      tokens[0].type.should eq(Awsm::Component::WIT::TokenType::Colon)
      tokens[1].type.should eq(Awsm::Component::WIT::TokenType::Semicolon)
      tokens[2].type.should eq(Awsm::Component::WIT::TokenType::Comma)
      tokens[3].type.should eq(Awsm::Component::WIT::TokenType::Equals)
      tokens[4].type.should eq(Awsm::Component::WIT::TokenType::Arrow)
      tokens[5].type.should eq(Awsm::Component::WIT::TokenType::LBrace)
      tokens[6].type.should eq(Awsm::Component::WIT::TokenType::RBrace)
      tokens[7].type.should eq(Awsm::Component::WIT::TokenType::LParen)
      tokens[8].type.should eq(Awsm::Component::WIT::TokenType::RParen)
      tokens[9].type.should eq(Awsm::Component::WIT::TokenType::LAngle)
      tokens[10].type.should eq(Awsm::Component::WIT::TokenType::RAngle)
    end

    it "tokenizes numbers" do
      lexer = Awsm::Component::WIT::Lexer.new("123 0 999")
      tokens = lexer.tokenize

      tokens[0].type.should eq(Awsm::Component::WIT::TokenType::Number)
      tokens[0].value.should eq("123")
      tokens[1].type.should eq(Awsm::Component::WIT::TokenType::Number)
      tokens[1].value.should eq("0")
      tokens[2].type.should eq(Awsm::Component::WIT::TokenType::Number)
      tokens[2].value.should eq("999")
    end

    it "tracks line and column numbers" do
      lexer = Awsm::Component::WIT::Lexer.new("foo\nbar")
      tokens = lexer.tokenize

      tokens[0].line.should eq(1)
      tokens[0].column.should eq(1)
      tokens[1].line.should eq(1) # Newline token
      tokens[2].line.should eq(2)
      tokens[2].column.should eq(1)
    end
  end
end
