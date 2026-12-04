from "./ScopeManager.mch" import *;
// mocha-lib-deps: mocha-string
// ============================================================
// parser.mch — Mocha Self-Hosted Parser
// Converts Token[] into ASTNode tree
// ============================================================

from "./lexer.mch" import *;
from "./ast.mch" import *;

// ============================================================
// Parser Error
// ============================================================

class MochaParseError {
    var message: str;
    var line:    int;
    var col:     int;

    function constructor(msg: str, l: int, c: int) -> null {
        this.message = msg;
        this.line    = l;
        this.col     = c;
    };
};

// ============================================================
// PARSER
// ============================================================

"""
parse_expression
  → parse_assignment
    → parse_or
      → parse_and
        → parse_equality
          → parse_comparison
            → parse_range
              → parse_addition
                → parse_multiplication
                  → parse_unary
                    → parse_postfix
                      → parse_primary
"""

class Parser {
    var tokens: Token[];
    var pos:    int;
    var known_tags:    str[];
    var known_classes: str[];

    function constructor(toks: Token[]) -> null {
        this.tokens = toks;
        this.pos = 0;
        this.known_tags = [];
        this.known_classes = [];

        // pre-scan: collect the name after every 'tag' and 'class' token
        var scan_i: int = 0;
        while (scan_i < toks.length) {
            if (scan_i + 1 < toks.length) {
                if (toks[scan_i].type == TokenType.TAG) {
                    this.known_tags.push(toks[scan_i + 1].value);
                };
                if (toks[scan_i].type == TokenType.CLASS) {
                    this.known_classes.push(toks[scan_i + 1].value);
                };
            };
            scan_i = scan_i + 1;
        };
    };

    function is_known_tag(name: str) -> bool {
        var ti: int = 0;
        while (ti < this.known_tags.length) {
            if (this.known_tags[ti] == name) {
                return true;
            };
            ti = ti + 1;
        };
        return false;
    };

    function is_known_class(name: str) -> bool {
        var ci: int = 0;
        while (ci < this.known_classes.length) {
            if (this.known_classes[ci] == name) {
                return true;
            };
            ci = ci + 1;
        };
        return false;
    };

    // --------------------------------------------------------
    // Helpers
    // --------------------------------------------------------

    function current() -> Token {
        if (this.pos < this.tokens.length) {
            return this.tokens[this.pos];
        };
        return this.tokens[this.tokens.length - 1]; // EOF
    };

    function peek(offset: int) -> Token {
        var idx: int = this.pos + offset;
        if (idx < this.tokens.length) {
            return this.tokens[idx];
        };
        return this.tokens[this.tokens.length - 1]; // EOF
    };

    function advance() -> Token {
        var tok: Token = this.current();
        this.pos = this.pos + 1;
        return tok;
    };

    function check(t: TokenType) -> bool {
        return this.current().type == t;
    };

    function pair(t: TokenType) -> bool {
        if (this.check(t)) {
            this.advance();
            return true;
        };
        return false;
    };

    function expect(t: TokenType, msg: str) -> Token {
        if (this.check(t)) {
            return this.advance();
        };
        var err: MochaParseError = MochaParseError(
            msg,
            this.current().line,
            this.current().col
        );
        mocha_error("MochaParseError at line " + str(err.line) + ", col " + str(err.col) + ": " + err.message);
        return this.current(); // dummy
    };

    function parse_error(msg: str) -> null {
        var err: MochaParseError = MochaParseError(
            msg,
            this.current().line,
            this.current().col
        );
        mocha_error("MochaParseError at line " + str(err.line) + ", col " + str(err.col) + ": " + err.message);
    };

    function make_node(kind: str) -> ASTNode {
        var node: ASTNode = ASTNode();
        node.kind = kind;
        var cur: Token = this.current();
        node.line = cur.line;
        node.col = cur.col;
        return node;
    };

    function make_node_at(kind: str, at: Token) -> ASTNode { var mn: ASTNode = ASTNode(); mn.kind = kind; mn.line = at.line; mn.col = at.col; return mn; };

    function parse_statement() -> ASTNode {
        match (this.current().type) {
            case TokenType.IMPORT:    return this.parse_import();
            case TokenType.FROM:      return this.parse_import();
            case TokenType.FUNCTION:  return this.parse_function();
            case TokenType.LOCAL:
                this.advance(); // consume 'local'
                if (!this.check(TokenType.FUNCTION)) {
                    mocha_error("Parse error", "Expected 'function' after 'local'");
                };
                var local_func: ASTNode = this.parse_function();
                local_func.flag2 = true; // is_local
                return local_func;
            case TokenType.ASYNC:
                this.advance(); // consume 'async'
                if (!this.check(TokenType.FUNCTION)) {
                    mocha_error("Parse error", "Expected 'function' after 'async'");
                };
                var async_func: ASTNode = this.parse_function();
                async_func.is_async = true;
                return async_func;
            case TokenType.CLASS:     return this.parse_class();
            case TokenType.INTERFACE: return this.parse_interface();
            case TokenType.TAG:       return this.parse_tag();
            case TokenType.EXTEND:    return this.parse_extend();
            case TokenType.VAR:       return this.parse_var();
            case TokenType.CONST:     return this.parse_const();
            case TokenType.RETURN:    return this.parse_return();
            case TokenType.IF:        return this.parse_if();
            case TokenType.WHILE:     return this.parse_while();
            case TokenType.DO:        return this.parse_do_while();
            case TokenType.FOR:       return this.parse_for();
            case TokenType.MATCH:     return this.parse_match();
            case TokenType.TRY:       return this.parse_try_rescue();
            case TokenType.FAIL:      return this.parse_fail();
            case TokenType.RETHROW:
                this.advance();
                this.expect(TokenType.SEMICOLON, "Expected ';' after 'rethrow'");
                return this.make_node("RethrowStmt");
            case TokenType.BREAK:
                this.advance();
                this.expect(TokenType.SEMICOLON, "Expected ';' after break");
                return this.make_node("BreakStmt");
            case TokenType.CONTINUE:
                this.advance();
                this.expect(TokenType.SEMICOLON, "Expected ';' after continue");
                return this.make_node("ContinueStmt");
            default: return this.parse_expr_stmt();
        };
    };

    function parse_var() -> ASTNode {
        var node: ASTNode = this.make_node("VarDecl");
        this.advance(); // consume 'var'
        var name_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected variable name after 'var'");
        node.value = name_tok.value;
        this.expect(TokenType.COLON, "Expected ':' after variable name");
        node.type_str = this.parse_type_str();
        if (this.pair(TokenType.ASSIGN)) {
            node.left = this.parse_expression();
        };
        this.expect(TokenType.SEMICOLON, "Expected ';' after variable declaration");
        return node;
    };

    function parse_const() -> ASTNode {
        var node: ASTNode = this.make_node("ConstDecl");
        this.advance(); // consume 'const'
        var name_tok: Token = this.expect(TokenType.CONST_IDENT, "Expected constant name after 'const'");
        node.value = name_tok.value;
        this.expect(TokenType.COLON, "Expected ':' after constant name");
        node.type_str = this.parse_type_str();
        this.expect(TokenType.ASSIGN, "Expected '=' after constant type");
        node.left = this.parse_expression();
        this.expect(TokenType.SEMICOLON, "Expected ';' after constant declaration");
        return node;
    };

    function expect_name(what: str) -> str {
        var tok: Token = this.current();
        if (tok.type != TokenType.IDENTIFIER && tok.type != TokenType.CONST_IDENT) {
            mocha_error("Parse error", "Expected " + what);
        };
        this.advance();
        return tok.value;
    };

    function parse_type_str() -> str {
        var base: str = "";

        if (this.check(TokenType.LPAREN)) {
            // Tuple type: (float, 3) or (float)
            this.advance(); // consume '('
            var elem_type: str = this.parse_type_str();
            base = "(" + elem_type;
            if (this.pair(TokenType.COMMA)) {
                var count_tok: Token = this.expect(TokenType.INT_LIT, "Expected an integer count in tuple type, e.g. (float, 3)");
                base = base + ", " + count_tok.value;
            };
            this.expect(TokenType.RPAREN, "Expected ')' to close tuple type");
            base = base + ")";
        } else if (this.check(TokenType.TYPE_DICT)) {
            this.advance();
            return "dict";
        } else if (this.check(TokenType.TYPE_SET)) {
            // set<T>, or set<null, T>
            this.advance();
            this.expect(TokenType.LT, "Expected '<' after 'set'");
            if (this.check(TokenType.NULL)) {
                this.advance();
                this.expect(TokenType.COMMA, "Expected ',' after null");
            };
            var inner_type: str = this.parse_type_str();
            this.expect(TokenType.GT, "Expected '>' to close set type");
            return "set<" + inner_type + ">";
        } else if (this.check(TokenType.LAMBDA)) {
            this.advance();
            return "lambda";
        } else if (this.check(TokenType.TYPE_INT) || this.check(TokenType.TYPE_VAST) || this.check(TokenType.TYPE_FLOAT) || this.check(TokenType.TYPE_STR) || this.check(TokenType.TYPE_BOOL) || this.check(TokenType.NULL) || this.check(TokenType.IDENTIFIER) || this.check(TokenType.CONST_IDENT)) {
            var tok: Token = this.current();
            this.advance();
            base = tok.value;
        } else {
            mocha_error("Parse error", "Expected a type annotation here (e.g. int, float, str, bool, or a class name)");
        };

        // Array dimensions: [] or [5], repeated
        while (this.check(TokenType.LBRACKET)) {
            this.advance(); // consume '['
            if (this.check(TokenType.RBRACKET)) {
                this.advance();
                base = base + "[]";
            } else {
                var size_tok: Token = this.expect(TokenType.INT_LIT, "Expected size or ']' in array type");
                this.expect(TokenType.RBRACKET, "Expected ']' to close array size");
                base = base + "[" + size_tok.value + "]";
            };
        };

        return base;
    };

    function parse_return() -> ASTNode {
        var node: ASTNode = this.make_node("ReturnStmt");
        this.advance(); // consume 'return'
        if (!this.check(TokenType.SEMICOLON)) {
            node.left = this.parse_expression();
        };
        this.expect(TokenType.SEMICOLON, "Expected ';' after return");
        return node;
    };

    function parse_if() -> ASTNode {
        var node: ASTNode = this.make_node("IfStmt");
        this.advance(); // consume 'if'
        this.expect(TokenType.LPAREN, "Expected '(' after 'if'");
        node.condition = this.parse_expression();
        this.expect(TokenType.RPAREN, "Expected ')' after if condition");
        this.expect(TokenType.LBRACE, "Expected '{' to open if body");
        while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
            node.body.push(this.parse_statement());
        };
        this.expect(TokenType.RBRACE, "Expected '}' to close if body");
        this.pair(TokenType.SEMICOLON);

        // else if / else
        while (this.check(TokenType.ELSE)) {
            this.advance(); // consume 'else'
            if (this.check(TokenType.IF)) {
                // else if
                var elif_node: ASTNode = this.make_node("ElseIf");
                this.advance(); // consume 'if'
                this.expect(TokenType.LPAREN, "Expected '(' after 'else if'");
                elif_node.condition = this.parse_expression();
                this.expect(TokenType.RPAREN, "Expected ')' after else if condition");
                this.expect(TokenType.LBRACE, "Expected '{' to open else if body");
                while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
                    elif_node.body.push(this.parse_statement());
                };
                this.expect(TokenType.RBRACE, "Expected '}' to close else if body");
                this.pair(TokenType.SEMICOLON);
                node.else_ifs.push(elif_node);
            } else {
                // else
                this.expect(TokenType.LBRACE, "Expected '{' to open else body");
                while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
                    node.else_body.push(this.parse_statement());
                };
                this.expect(TokenType.RBRACE, "Expected '}' to close else body");
                this.pair(TokenType.SEMICOLON);
                break;
            };
        };
        return node;
    };
    function parse_while() -> ASTNode {
        var node: ASTNode = this.make_node("WhileLoop");
        this.advance(); // consume 'while'
        this.expect(TokenType.LPAREN, "Expected '(' after 'while'");
        node.condition = this.parse_expression();
        this.expect(TokenType.RPAREN, "Expected ')' after while condition");
        this.expect(TokenType.LBRACE, "Expected '{' to open while body");
        while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
            node.body.push(this.parse_statement());
        };
        this.expect(TokenType.RBRACE, "Expected '}' to close while body");
        this.pair(TokenType.SEMICOLON);
        return node;
    };
    
    function parse_do_while() -> ASTNode {
        var node: ASTNode = this.make_node("DoWhileLoop");
        this.advance(); // consume 'do'
        this.expect(TokenType.LBRACE, "Expected '{' to open do body");
        while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
            node.body.push(this.parse_statement());
        };
        this.expect(TokenType.RBRACE, "Expected '}' to close do body");
        this.expect(TokenType.WHILE, "Expected 'while' after do block");
        this.expect(TokenType.LPAREN, "Expected '(' after 'while'");
        node.condition = this.parse_expression();
        this.expect(TokenType.RPAREN, "Expected ')' after do-while condition");
        this.expect(TokenType.SEMICOLON, "Expected ';' after do-while loop");
        return node;
    };

    function parse_try_rescue() -> ASTNode {
        var node: ASTNode = this.make_node("TryRescue");
        this.advance(); // consume 'try'
        this.expect(TokenType.LBRACE, "Expected '{' to open try body");
        while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
            node.body.push(this.parse_statement());
        };
        this.expect(TokenType.RBRACE, "Expected '}' to close try body");

        this.expect(TokenType.RESCUE, "Expected 'rescue' after try block");

        // optional binding: rescue, e
        if (this.check(TokenType.COMMA)) {
            this.advance();
            var bind_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected binding name after ','");
            node.value = bind_tok.value;
        };

        this.expect(TokenType.LBRACE, "Expected '{' to open rescue body");
        while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
            node.else_body.push(this.parse_statement());
        };
        this.expect(TokenType.RBRACE, "Expected '}' to close rescue body");
        this.expect(TokenType.SEMICOLON, "Expected ';' after try/rescue");
        return node;
    };

    function parse_fail() -> ASTNode {
        var node: ASTNode = this.make_node("FailStmt");
        this.advance(); // consume 'fail'
        node.left = this.parse_expression();
        this.expect(TokenType.SEMICOLON, "Expected ';' after 'fail'");
        return node;
    };

    function parse_for() -> ASTNode {
        this.advance(); // consume 'for'
        
        // for each loop
        if (this.check(TokenType.EACH)) {
            this.advance(); // consume 'each'
            var node: ASTNode = this.make_node("ForEachLoop");
            var var_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected variable name after 'each'");
            node.value = var_tok.value;
            this.expect(TokenType.IN, "Expected 'in' after variable name");
            if (this.check(TokenType.LT)) {
                // for each x in <set>
                this.advance();
                node.left = this.parse_primary();
                this.expect(TokenType.GT, "Expected '>' to close set in 'for each'");
                node.flag1 = true;
            } else {
                node.left = this.parse_expression();
            };
            this.expect(TokenType.LBRACE, "Expected '{' to open for each body");
            while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
                node.body.push(this.parse_statement());
            };
            this.expect(TokenType.RBRACE, "Expected '}' to close for each body");
            this.pair(TokenType.SEMICOLON);
            return node;
        };

        // regular for loop
        var node: ASTNode = this.make_node("ForLoop");
        this.expect(TokenType.LPAREN, "Expected '(' after 'for'");
        node.left = this.parse_statement();   // init
        node.condition = this.parse_expression();
        this.expect(TokenType.SEMICOLON, "Expected ';' after for condition");
        node.right = this.parse_expression(); // step
        this.expect(TokenType.RPAREN, "Expected ')' after for clauses");
        this.expect(TokenType.LBRACE, "Expected '{' to open for body");
        while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
            node.body.push(this.parse_statement());
        };
        this.expect(TokenType.RBRACE, "Expected '}' to close for body");
        this.pair(TokenType.SEMICOLON);
        return node;
    };

    function parse_match() -> ASTNode {
        var node: ASTNode = this.make_node("MatchStmt");
        this.advance(); // consume 'match'
        this.expect(TokenType.LPAREN, "Expected '(' after 'match'");
        node.left = this.parse_expression();
        this.expect(TokenType.RPAREN, "Expected ')' after match value");
        this.expect(TokenType.LBRACE, "Expected '{' to open match body");

        while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
            var case_node: ASTNode = this.make_node("CaseNode");

            if (this.check(TokenType.DEFAULT)) {
                this.advance();
                case_node.flag1 = true; // is_default
            } else {
                this.expect(TokenType.CASE, "Expected 'case' or 'default' in match");

                if (this.check(TokenType.IDENTIFIER) || this.check(TokenType.CONST_IDENT)) {
                    // case x when x < 60   or   case TokenType.INT_LIT
                    var pattern: ASTNode = this.make_node("Identifier");
                    if (this.check(TokenType.CONST_IDENT)) {
                        var cname: Token = this.expect(TokenType.CONST_IDENT, "Expected name in case pattern");
                        pattern.value = cname.value;
                    } else {
                        var iname: Token = this.expect(TokenType.IDENTIFIER, "Expected name in case pattern");
                        pattern.value = iname.value;
                    };

                    while (this.check(TokenType.DOT)) {
                        this.advance();
                        var member_text: str = "";
                        if (this.check(TokenType.CONST_IDENT)) {
                            var mc: Token = this.expect(TokenType.CONST_IDENT, "Expected member name after '.'");
                            member_text = mc.value;
                        } else {
                            var mi: Token = this.expect(TokenType.IDENTIFIER, "Expected member name after '.'");
                            member_text = mi.value;
                        };
                        pattern = this.wrap_node("MemberAccess", pattern, member_text);
                    };

                    case_node.left = pattern;
                    if (this.check(TokenType.WHEN)) {
                        this.advance();
                        case_node.condition = this.parse_expression();
                    };
                } else {
                    // case 100   or   case 90..99
                    var start_expr: ASTNode = this.parse_expression();
                    if (this.check(TokenType.RANGE)) {
                        this.advance();
                        var end_expr: ASTNode = this.parse_expression();
                        var range_node: ASTNode = this.make_node("RangeNode");
                        range_node.left = start_expr;
                        range_node.right = end_expr;
                        case_node.left = range_node;
                    } else {
                        case_node.left = start_expr;
                    };
                };
            };

            this.expect(TokenType.COLON, "Expected ':' after case pattern");

            // body: statements until next case/default/}
            while (!this.check(TokenType.CASE) && !this.check(TokenType.DEFAULT) &&
                !this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
                case_node.body.push(this.parse_statement());
            };

            node.cases.push(case_node);
        };

        this.expect(TokenType.RBRACE, "Expected '}' to close match");
        this.pair(TokenType.SEMICOLON);
        return node;
    };

    function parse_function() -> ASTNode {
        var node: ASTNode = this.make_node("FunctionDecl");
        this.advance(); // consume 'function'

        var name_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected function name");
        node.value = name_tok.value;

        this.expect(TokenType.LPAREN, "Expected '(' after function name");

        // params
        while (!this.check(TokenType.RPAREN) && !this.check(TokenType.EOF)) {
            if (this.check(TokenType.DID_LOAD)) {
                this.advance();
                var dl_node: ASTNode = this.make_node("Param");
                dl_node.value = "didLoad";
                dl_node.flag1 = true; // has_didLoad
                node.params.push(dl_node);
            } else if (this.check(TokenType.PLUS)) {
                this.advance(); // consume '+'
                node.is_variadic = true;
                break; // must be last
            } else {
                var param: ASTNode = this.make_node("Param");
                var p_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected parameter name");
                param.value = p_tok.value;
                this.expect(TokenType.COLON, "Expected ':' after parameter name");
                param.type_str = this.parse_type_str();
                if (this.pair(TokenType.ASSIGN)) { param.left = this.parse_expression(); }; node.params.push(param);
            };
            if (!this.check(TokenType.RPAREN) && !this.check(TokenType.PLUS)) {
                this.expect(TokenType.COMMA, "Expected ',' between parameters");
            };
        };

        this.expect(TokenType.RPAREN, "Expected ')' after parameters");
        this.expect(TokenType.ARROW, "Expected '->' after parameters");
        node.type_str = this.parse_type_str(); // return type

        // native?
        if (this.check(TokenType.NATIVE)) {
            this.advance();
            var native_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected native function name");
            node.extra = native_tok.value; // native_name
            node.flag2 = true; // is_native
            this.expect(TokenType.SEMICOLON, "Expected ';' after native declaration");
            return node;
        };

        // body
        this.expect(TokenType.LBRACE, "Expected '{' to open function body");
        while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
            node.body.push(this.parse_statement());
        };
        this.expect(TokenType.RBRACE, "Expected '}' to close function body");
        this.pair(TokenType.SEMICOLON);
        return node;
    };

    function parse_class() -> ASTNode {
        var node: ASTNode = this.make_node("ClassDecl");
        this.advance(); // consume 'class'

        node.value = this.expect_name("class name");

        // extends
        if (this.check(TokenType.EXTENDS)) {
            this.advance();
            var parent: ASTNode = this.make_node("Parent");
            parent.value = this.expect_name("parent class name");
            node.children.push(parent);
            while (this.pair(TokenType.COMMA)) {
                var p2: ASTNode = this.make_node("Parent");
                p2.value = this.expect_name("parent class name");
                node.children.push(p2);
            };
        };

        // implements
        if (this.check(TokenType.IMPLEMENTS)) {
            this.advance();
            var iface: ASTNode = this.make_node("Interface");
            iface.value = this.expect_name("interface name");
            node.else_ifs.push(iface); // reuse else_ifs for interfaces
            while (this.pair(TokenType.COMMA)) {
                var i2: ASTNode = this.make_node("Interface");
                i2.value = this.expect_name("interface name");
                node.else_ifs.push(i2);
            };
        };

        this.expect(TokenType.LBRACE, "Expected '{' to open class body");

        while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
            // doc comments before this member
            var member_doc: str = this.collect_doc();

            // visibility modifier
            var visibility: str = "public";
            if (this.check(TokenType.PRIVATE)) {
                this.advance();
                visibility = "private";
            } else if (this.check(TokenType.PROTECTED)) {
                this.advance();
                visibility = "protected";
            };

            // shared
            var is_shared: bool = false;
            if (this.check(TokenType.SHARED)) {
                this.advance();
                is_shared = true;
            };

            // async
            var member_async: bool = false;
            if (this.check(TokenType.ASYNC)) {
                this.advance();
                member_async = true;
            };

            // weak: only valid directly before 'var'
            var is_weak: bool = false;
            if (this.check(TokenType.WEAK)) {
                this.advance();
                is_weak = true;
                if (!this.check(TokenType.VAR)) {
                    this.parse_error("'weak' can only be used on a field: weak var name: Type;");
                };
            };

            // field
            if (this.check(TokenType.VAR)) {
                this.advance();
                var field: ASTNode = this.make_node("FieldDecl");
                var f_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected field name");
                field.value = f_tok.value;
                this.expect(TokenType.COLON, "Expected ':' after field name");
                field.type_str = this.parse_type_str();
                field.extra = visibility;
                field.flag1 = is_shared;
                field.flag2 = is_weak;
                if (this.pair(TokenType.ASSIGN)) {
                    if (is_weak) {
                        this.parse_error("A weak field cannot have an initial value; assign it later with this.name = ...;");
                    };
                    field.left = this.parse_expression();
                };
                this.expect(TokenType.SEMICOLON, "Expected ';' after field declaration");
                node.body.push(field);

            // method
            } else if (this.check(TokenType.FUNCTION)) {
                var method: ASTNode = this.parse_function();
                method.kind = "MethodDecl";
                method.extra = visibility;
                method.flag1 = is_shared;
                method.is_async = member_async;
                method.doc_text = member_doc;
                node.body.push(method);
            } else {
                this.parse_error("Expected field or method in class body");
                this.advance(); // skip unknown token
            };
        };

        this.expect(TokenType.RBRACE, "Expected '}' to close class body");
        this.pair(TokenType.SEMICOLON);
        return node;
    };

    function parse_interface() -> ASTNode {
        var node: ASTNode = this.make_node("InterfaceDecl");
        this.advance(); // consume 'interface'
        var name_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected interface name");
        node.value = name_tok.value;
        this.expect(TokenType.LBRACE, "Expected '{' to open interface body");

        while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
            this.expect(TokenType.FUNCTION, "Expected 'function' in interface body");
            var method: ASTNode = this.make_node("InterfaceMethod");
            var m_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected method name");
            method.value = m_tok.value;
            this.expect(TokenType.LPAREN, "Expected '(' after method name");
            while (!this.check(TokenType.RPAREN) && !this.check(TokenType.EOF)) {
                var param: ASTNode = this.make_node("Param");
                var p_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected parameter name");
                param.value = p_tok.value;
                this.expect(TokenType.COLON, "Expected ':' after parameter name");
                param.type_str = this.parse_type_str();
                method.params.push(param);
                if (!this.check(TokenType.RPAREN)) {
                    this.expect(TokenType.COMMA, "Expected ',' between parameters");
                };
            };
            this.expect(TokenType.RPAREN, "Expected ')' after parameters");
            method.type_str = "null";
            if (this.pair(TokenType.ARROW)) {
                method.type_str = this.parse_type_str();
            };
            this.expect(TokenType.SEMICOLON, "Expected ';' after interface method");
            node.body.push(method);
        };

        this.expect(TokenType.RBRACE, "Expected '}' to close interface");
        this.pair(TokenType.SEMICOLON);
        return node;
    };

    function parse_tag() -> ASTNode {
        var node: ASTNode = this.make_node("TagDecl");
        this.advance(); // consume 'tag'
        var name_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected tag name");
        node.value = name_tok.value;
        this.expect(TokenType.LBRACE, "Expected '{' to open tag body");

        while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
            var member: ASTNode = this.make_node("TagMember");
            var m_tok: Token = this.expect(TokenType.CONST_IDENT, "Expected tag member name");
            member.value = m_tok.value;
            node.children.push(member);
            if (!this.check(TokenType.RBRACE)) {
                this.expect(TokenType.COMMA, "Expected ',' between tag members");
            };
        };

        this.expect(TokenType.RBRACE, "Expected '}' to close tag");
        this.pair(TokenType.SEMICOLON);
        return node;
    };

    function parse_extend() -> ASTNode {
        var node: ASTNode = this.make_node("ExtendDecl");
        this.advance(); // consume 'extend'
        node.value = this.parse_type_str(); // type being extended
        this.expect(TokenType.LBRACE, "Expected '{' to open extend body");

        while (!this.check(TokenType.RBRACE) && !this.check(TokenType.EOF)) {
            var member_doc: str = this.collect_doc();
            var is_local: bool = false;
            if (this.check(TokenType.LOCAL)) {
                this.advance();
                is_local = true;
            };
            if (this.check(TokenType.FUNCTION)) {
                var func: ASTNode = this.parse_function();
                func.kind = "ExtendMethod";
                func.flag2 = is_local;
                func.doc_text = member_doc;
                node.body.push(func);
            } else {
                mocha_error("Parse error", "Only function declarations are currently supported in extend blocks, got '" + this.current().value + "'");
            };
        };

        this.expect(TokenType.RBRACE, "Expected '}' to close extend");
        this.pair(TokenType.SEMICOLON);
        return node;
    };

    function parse_import() -> ASTNode {
        var node: ASTNode = this.make_node("ImportStmt");

        // syntax 1: import ModuleName from "source" as alias;
        if (this.check(TokenType.IMPORT)) {
            this.advance(); // consume 'import'
            // from "source" import *
            if (this.check(TokenType.FROM)) {
                this.advance(); // consume 'from'
                var src_tok: Token = this.expect(TokenType.STR_LIT, "Expected source string");
                node.type_str = src_tok.value; // source
                this.expect(TokenType.IMPORT, "Expected 'import' after source");
                this.expect(TokenType.STAR, "Expected '*' after import");  
                this.expect(TokenType.SEMICOLON, "Expected ';' after import");
                node.value = "*";
                return node;
            };
            var mod_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected module name");
            node.value = mod_tok.value; // module name
            this.expect(TokenType.FROM, "Expected 'from' after module name");
            var src_tok2: Token = this.expect(TokenType.STR_LIT, "Expected source string");
            node.type_str = src_tok2.value; // source
            if (this.check(TokenType.AS)) {
                this.advance();
                var alias_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected alias after 'as'");
                node.extra = alias_tok.value; // alias
            };
            this.expect(TokenType.SEMICOLON, "Expected ';' after import");
            return node;
        };

        // syntax 2: from "source" import *;
        this.advance(); // consume 'from'
        var src_tok3: Token = this.expect(TokenType.STR_LIT, "Expected source string");
        node.type_str = src_tok3.value; // source
        this.expect(TokenType.IMPORT, "Expected 'import' after source");
        this.expect(TokenType.STAR, "Expected '*'");
        this.expect(TokenType.SEMICOLON, "Expected ';' after import");
        node.value = "*";
        return node;
    };

    function parse_expr_stmt() -> ASTNode {
        var node: ASTNode = this.make_node("ExprStmt");
        node.left = this.parse_expression();
        this.expect(TokenType.SEMICOLON, "Expected ';' after expression");
        return node;
    };

    function parse_expression() -> ASTNode {
        return this.parse_assignment();
    };

    function parse_assignment() -> ASTNode {
        var left: ASTNode = this.parse_or();

        // Assignment
        if (this.check(TokenType.ASSIGN)) {
            this.advance();
            var val: ASTNode = this.parse_assignment();
            var node: ASTNode = this.make_node("Assignment");
            node.left = left;
            node.right = val;
            return node;
        };

        // Compound assignment
        if (this.check(TokenType.PLUS_ASSIGN) || this.check(TokenType.MINUS_ASSIGN) ||
            this.check(TokenType.STAR_ASSIGN) || this.check(TokenType.SLASH_ASSIGN)) {
            var op_tok: Token = this.advance();
            var val2: ASTNode = this.parse_assignment();
            var node2: ASTNode = this.make_node("CompoundAssignment");
            node2.left = left;
            node2.value = op_tok.value;
            node2.right = val2;
            return node2;
        };

        return left;
    };

    function make_binary(left: ASTNode, op_tok: Token, right: ASTNode) -> ASTNode {
        var bin: ASTNode = this.make_node_at("BinaryOp", op_tok);
        bin.left = left;
        bin.value = op_tok.value;
        bin.right = right;
        return bin;
    };

    function parse_or() -> ASTNode {
        var left: ASTNode = this.parse_and();
        while (this.check(TokenType.OR)) {
            var op_tok: Token = this.advance();
            var right: ASTNode = this.parse_and();
            left = this.make_binary(left, op_tok, right);
        };
        return left;
    };

    function parse_and() -> ASTNode {
        var left: ASTNode = this.parse_bit_or();
        while (this.check(TokenType.AND)) {
            var op_tok: Token = this.advance();
            var right: ASTNode = this.parse_bit_or();
            left = this.make_binary(left, op_tok, right);
        };
        return left;
    };

    function parse_bit_or() -> ASTNode {
        var left: ASTNode = this.parse_bit_xor();
        while (this.check(TokenType.BIT_OR)) {
            var op_tok: Token = this.advance();
            var right: ASTNode = this.parse_bit_xor();
            left = this.make_binary(left, op_tok, right);
        };
        return left;
    };

    function parse_bit_xor() -> ASTNode {
        var left: ASTNode = this.parse_bit_and();
        while (this.check(TokenType.BIT_XOR)) {
            var op_tok: Token = this.advance();
            var right: ASTNode = this.parse_bit_and();
            left = this.make_binary(left, op_tok, right);
        };
        return left;
    };

    function parse_bit_and() -> ASTNode {
        var left: ASTNode = this.parse_equality();
        while (this.check(TokenType.BIT_AND)) {
            var op_tok: Token = this.advance();
            var right: ASTNode = this.parse_equality();
            left = this.make_binary(left, op_tok, right);
        };
        return left;
    };

    function parse_equality() -> ASTNode {
        var left: ASTNode = this.parse_comparison();
        while (this.check(TokenType.EQ) || this.check(TokenType.NEQ)) {
            var op_tok: Token = this.advance();
            var right: ASTNode = this.parse_comparison();
            left = this.make_binary(left, op_tok, right);
        };
        return left;
    };

    function parse_comparison() -> ASTNode {
        var left: ASTNode = this.parse_shift();
        while (this.check(TokenType.LT) || this.check(TokenType.GT) ||
            this.check(TokenType.LTE) || this.check(TokenType.GTE)) {
            var op_tok: Token = this.advance();
            var right: ASTNode = this.parse_shift();
            left = this.make_binary(left, op_tok, right);
        };
        return left;
    };

    function parse_shift() -> ASTNode {
        var left: ASTNode = this.parse_addition();
        while (this.check(TokenType.BIT_SHL) || this.check(TokenType.BIT_SHR)) {
            var op_tok: Token = this.advance();
            var right: ASTNode = this.parse_addition();
            left = this.make_binary(left, op_tok, right);
        };
        return left;
    };

    function parse_addition() -> ASTNode {
        var left: ASTNode = this.parse_multiplication();
        while (this.check(TokenType.PLUS) || this.check(TokenType.MINUS)) {
            var op_tok: Token = this.advance();
            var right: ASTNode = this.parse_multiplication();
            left = this.make_binary(left, op_tok, right);
        };
        return left;
    };

    function parse_multiplication() -> ASTNode {
        var left: ASTNode = this.parse_unary();
        while (this.check(TokenType.STAR) || this.check(TokenType.SLASH) ||
            this.check(TokenType.PERCENT)) {
            var op_tok: Token = this.advance();
            var right: ASTNode = this.parse_unary();
            left = this.make_binary(left, op_tok, right);
        };
        return left;
    };

    function parse_unary() -> ASTNode {
        if (this.check(TokenType.NOT)) {
            var op_tok: Token = this.advance();
            var node: ASTNode = this.make_node_at("UnaryOp", op_tok);
            node.value = op_tok.value;
            node.right = this.parse_unary();
            return node;
        };
        if (this.check(TokenType.MINUS)) {
            var op_tok2: Token = this.advance();
            var node2: ASTNode = this.make_node_at("UnaryOp", op_tok2);
            node2.value = "-";
            node2.right = this.parse_unary();
            return node2;
        };
        if (this.check(TokenType.BIT_NOT)) {
            var op_tok5: Token = this.advance();
            var node5: ASTNode = this.make_node_at("UnaryOp", op_tok5);
            node5.value = op_tok5.value;
            node5.right = this.parse_unary();
            return node5;
        };
        if (this.check(TokenType.PLUS_PLUS)) {
            var op_tok3: Token = this.advance();
            var node3: ASTNode = this.make_node_at("PreIncrement", op_tok3);
            node3.value = "++";
            node3.right = this.parse_unary();
            return node3;
        };
        if (this.check(TokenType.MINUS_MINUS)) {
            var op_tok4: Token = this.advance();
            var node4: ASTNode = this.make_node_at("PreDecrement", op_tok4);
            node4.value = "--";
            node4.right = this.parse_unary();
            return node4;
        };
        return this.parse_postfix();
    };

    function wrap_node(kind: str, child: ASTNode, text: str) -> ASTNode {
        var n: ASTNode = this.make_node(kind);
        n.left = child;
        n.value = text;
        return n;
    };

    function make_pair_node(kind: str, first: ASTNode, second: ASTNode) -> ASTNode {
        var n: ASTNode = this.make_node(kind);
        n.left = first;
        n.right = second;
        return n;
    };

    function make_index2d_node(obj: ASTNode, row: ASTNode, col: ASTNode) -> ASTNode {
        var n: ASTNode = this.make_node("Index2DAccess");
        n.left = obj;
        n.condition = row;
        n.right = col;
        return n;
    };

    function make_tuple_access_node(obj: ASTNode, idx_val: int) -> ASTNode {
        var n: ASTNode = this.make_node("TupleAccess");
        n.left = obj;
        n.int_val = idx_val;
        return n;
    };

    function make_named_node(kind: str, text: str, extra_text: str, type_text: str) -> ASTNode {
        var n: ASTNode = this.make_node(kind);
        n.value = text;
        n.extra = extra_text;
        n.type_str = type_text;
        return n;
    };

    function parse_postfix() -> ASTNode {
        var expr: ASTNode = this.parse_primary();

        while (true) {
            // post increment/decrement
            if (this.check(TokenType.PLUS_PLUS)) {
                this.advance();
                expr = this.wrap_node("PostIncrement", expr, "++");
            } else if (this.check(TokenType.MINUS_MINUS)) {
                this.advance();
                expr = this.wrap_node("PostIncrement", expr, "--");
            // member access
            } else if (this.check(TokenType.DOT)) {
                var dot_tok: Token = this.advance();
                var mem_name: str = "";
                if (this.check(TokenType.CONST_IDENT)) {
                    mem_name = this.advance().value;
                } else {
                    mem_name = this.expect(TokenType.IDENTIFIER, "Expected member name after '.'").value;
                };

                if (expr.kind == "Identifier" && this.is_known_tag(expr.value) && !this.check(TokenType.DOT)) {
                    // TagAccess: Color.RED
                    expr = this.make_named_node("TagAccess", expr.value, mem_name, "");
                } else if (expr.kind == "Identifier" && this.is_known_class(expr.value) && this.check(TokenType.DOT)) {
                    // QualifiedMethodCall: Bird.p.breathe()
                    this.advance(); // consume second '.'
                    var qm_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected method name");
                    this.expect(TokenType.LPAREN, "Expected '(' after method name");
                    expr = this.make_named_node("QualifiedMethodCall", expr.value, mem_name, qm_tok.value);
                    while (!this.check(TokenType.RPAREN) && !this.check(TokenType.EOF)) {
                        expr.args.push(this.parse_call_arg());
                        if (!this.check(TokenType.RPAREN)) {
                            this.expect(TokenType.COMMA, "Expected ',' between arguments");
                        };
                    };
                    this.expect(TokenType.RPAREN, "Expected ')' after arguments");
                } else {
                    expr = this.wrap_node("MemberAccess", expr, mem_name); expr.line = dot_tok.line; expr.col = dot_tok.col;
                };
            // index access
            } else if (this.check(TokenType.LBRACKET)) {
                this.advance();
                // check for 2D col slice [][c]
                if (this.check(TokenType.RBRACKET)) {
                    this.advance();
                    this.expect(TokenType.LBRACKET, "Expected '[' for col slice");
                    var col_idx: ASTNode = this.parse_expression();
                    this.expect(TokenType.RBRACKET, "Expected ']' after col index");
                    expr = this.make_pair_node("ColSlice", expr, col_idx);
                } else {
                    var idx: ASTNode = this.parse_expression();
                    this.expect(TokenType.RBRACKET, "Expected ']' after index");
                    // check for 2D [r][]
                    if (this.check(TokenType.LBRACKET)) {
                        this.advance();
                        if (this.check(TokenType.RBRACKET)) {
                            this.advance();
                            expr = this.make_pair_node("RowSlice", expr, idx);
                        } else {
                            var col_idx2: ASTNode = this.parse_expression();
                            this.expect(TokenType.RBRACKET, "Expected ']' after col index");
                            expr = this.make_index2d_node(expr, idx, col_idx2);
                        };
                    } else {
                        expr = this.make_pair_node("IndexAccess", expr, idx);
                    };
                };
            // tuple access #
            } else if (this.check(TokenType.HASH)) {
                this.advance();
                var idx_tok: Token = this.expect(TokenType.INT_LIT, "Expected index after '#'");
                expr = this.make_tuple_access_node(expr, idx_tok.value.toInt());
            // function call
            } else if (this.check(TokenType.LPAREN)) {
                var lp_tok: Token = this.advance();
                // retype(type_name): the type word must stay a plain identifier, not become a cast
                var call_is_retype: bool = false;
                if (expr.kind == "MemberAccess") {
                    if (expr.value == "retype") { call_is_retype = true; };
                };
                expr = this.wrap_node("FunctionCall", expr, ""); expr.line = lp_tok.line; expr.col = lp_tok.col;
                while (!this.check(TokenType.RPAREN) && !this.check(TokenType.EOF)) {
                    if (call_is_retype && expr.args.length == 0) {
                        var rt_tok: Token = this.advance();
                        var rt_node: ASTNode = this.make_node("Identifier");
                        rt_node.value = rt_tok.value;
                        expr.args.push(rt_node);
                    } else {
                        expr.args.push(this.parse_call_arg());
                    };
                    if (!this.check(TokenType.RPAREN)) {
                        this.expect(TokenType.COMMA, "Expected ',' between arguments");
                    };
                };
                this.expect(TokenType.RPAREN, "Expected ')' after arguments");
            } else {
                break;
            };
        };
        return expr;
    };

    function parse_call_arg() -> ASTNode {
        // keyword argument: newLine=true
        if (this.check(TokenType.NEWLINE_ARG)) {
            this.advance();
            this.expect(TokenType.ASSIGN, "Expected '=' after 'newLine'");
            var nl_val: ASTNode = this.parse_expression();
            var nl_node: ASTNode = this.make_node("NamedArg");
            nl_node.value = "newLine";
            nl_node.left = nl_val;
            return nl_node;
        };

        // keyword argument: start=true
        if (this.check(TokenType.START_ARG)) {
            this.advance();
            this.expect(TokenType.ASSIGN, "Expected '=' after 'start'");
            var st_val: ASTNode = this.parse_expression();
            var st_node: ASTNode = this.make_node("NamedArg");
            st_node.value = "start";
            st_node.left = st_val;
            return st_node;
        };

        // generic named argument: identifier=value
        if (this.check(TokenType.IDENTIFIER) && this.peek(1).type == TokenType.ASSIGN) {
            var gn_tok: Token = this.advance();
            this.advance(); // consume '='
            var gn_val: ASTNode = this.parse_expression();
            var gn_node: ASTNode = this.make_node("NamedArg");
            gn_node.value = gn_tok.value;
            gn_node.left = gn_val;
            return gn_node;
        };

        return this.parse_expression();
    };

    function parse_lambda() -> ASTNode {
        var node: ASTNode = this.make_node("LambdaExpr");
        this.advance(); // consume 'lambda'
        this.expect(TokenType.LPAREN, "Expected '(' after 'lambda'");

        // params
        while (!this.check(TokenType.RPAREN) && !this.check(TokenType.EOF)) {
            var param: ASTNode = this.make_node("Param");
            var p_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected parameter name");
            param.value = p_tok.value;
            this.expect(TokenType.COLON, "Expected ':' after parameter name");
            param.type_str = this.parse_type_str();
            if (this.pair(TokenType.ASSIGN)) { param.left = this.parse_expression(); }; node.params.push(param);
            if (!this.check(TokenType.RPAREN)) {
                this.expect(TokenType.COMMA, "Expected ',' between lambda parameters");
            };
        };

        this.expect(TokenType.RPAREN, "Expected ')' after lambda parameters");
        this.expect(TokenType.ARROW, "Expected '->' after lambda parameters");
        node.type_str = this.parse_type_str(); // return type
        this.expect(TokenType.COLON, "Expected ':' after lambda return type");
        node.left = this.parse_expression(); // lambda body — single expression
        return node;
    };

    function parse_primary() -> ASTNode {
        var tok: Token = this.current();

        match (tok.type) {
            case TokenType.INT_LIT:
                this.advance();
                var int_node: ASTNode = this.make_node("IntLiteral");
                int_node.int_val = tok.value.toInt();
                return int_node;
            case TokenType.FLOAT_LIT:
                this.advance();
                var float_node: ASTNode = this.make_node("FloatLiteral");
                float_node.real_val = tok.value.toFloat();
                return float_node;
            case TokenType.COMPLEX_LIT:
                this.advance();
                var complex_node: ASTNode = this.make_node("ComplexLiteral");
                complex_node.real_val = tok.value.toFloat();
                return complex_node;
            case TokenType.STR_LIT:
                if (tok.value.length >= 6 && this.peek(1).type == TokenType.DOT) {
                    if (tok.value.substring(0, 5) == "mocha-") {
                        // library call: "mocha-math".sin(45.0)
                        var lib_node: ASTNode = this.make_node("LibQualifiedCall");
                        lib_node.extra = tok.value;
                        this.advance();   // the string
                        this.advance();   // the dot
                        var lib_fn: Token = this.expect(TokenType.IDENTIFIER, "Expected function name after '.'");
                        lib_node.value = lib_fn.value;
                        this.expect(TokenType.LPAREN, "Expected '(' after function name");
                        if (this.check(TokenType.RPAREN) == false) {
                            lib_node.args.push(this.parse_call_arg());
                            while (this.pair(TokenType.COMMA)) {
                                lib_node.args.push(this.parse_call_arg());
                            };
                        };
                        this.expect(TokenType.RPAREN, "Expected ')' after arguments");
                        return lib_node;
                    };
                };
                this.advance();
                var str_node: ASTNode = this.make_node("StrLiteral");
                str_node.value = tok.value;
                return str_node;
            case TokenType.BOOL_LIT:
                this.advance();
                var bool_node: ASTNode = this.make_node("BoolLiteral");
                bool_node.bool_val = tok.value == "true";
                return bool_node;
            case TokenType.NULL:
                this.advance();
                var null_lit_node: ASTNode = this.make_node("NullLiteral");
                return null_lit_node;
            case TokenType.IDENTIFIER:
                this.advance();
                var ident_node: ASTNode = this.make_node_at("Identifier", tok);
                ident_node.value = tok.value;
                return ident_node;
            case TokenType.PRINT:
                this.advance();
                var print_name_node: ASTNode = this.make_node("Identifier");
                print_name_node.value = tok.value;
                return print_name_node;
            case TokenType.CONST_IDENT:
                this.advance();
                var const_node: ASTNode = this.make_node("Identifier");
                const_node.value = tok.value;
                const_node.flag1 = true;
                return const_node;
            case TokenType.TYPE_INT:
                this.advance();
                var cast_int_node: ASTNode = this.make_node("TypeCast");
                cast_int_node.value = tok.value;
                this.expect(TokenType.LPAREN, "Expected '(' after type cast");
                cast_int_node.left = this.parse_expression();
                this.expect(TokenType.RPAREN, "Expected ')' after type cast");
                return cast_int_node;
            case TokenType.TYPE_FLOAT:
                this.advance();
                var cast_float_node: ASTNode = this.make_node("TypeCast");
                cast_float_node.value = tok.value;
                this.expect(TokenType.LPAREN, "Expected '(' after type cast");
                cast_float_node.left = this.parse_expression();
                this.expect(TokenType.RPAREN, "Expected ')' after type cast");
                return cast_float_node;
            case TokenType.TYPE_STR:
                this.advance();
                var cast_str_node: ASTNode = this.make_node("TypeCast");
                cast_str_node.value = tok.value;
                this.expect(TokenType.LPAREN, "Expected '(' after type cast");
                cast_str_node.left = this.parse_expression();
                this.expect(TokenType.RPAREN, "Expected ')' after type cast");
                return cast_str_node;
            case TokenType.TYPE_BOOL:
                this.advance();
                var cast_bool_node: ASTNode = this.make_node("TypeCast");
                cast_bool_node.value = tok.value;
                this.expect(TokenType.LPAREN, "Expected '(' after type cast");
                cast_bool_node.left = this.parse_expression();
                this.expect(TokenType.RPAREN, "Expected ')' after type cast");
                return cast_bool_node;
            case TokenType.TYPE_VAST:
                this.advance();
                var cast_vast_node: ASTNode = this.make_node("TypeCast");
                cast_vast_node.value = tok.value;
                this.expect(TokenType.LPAREN, "Expected '(' after type cast");
                cast_vast_node.left = this.parse_expression();
                this.expect(TokenType.RPAREN, "Expected ')' after type cast");
                return cast_vast_node;
            case TokenType.THIS:
                this.advance();
                return this.make_node("This");
            case TokenType.ALLOC:
                this.advance();
                var alloc_node: ASTNode = this.make_node("AllocArray");
                if (this.check(TokenType.TYPE_INT) || this.check(TokenType.TYPE_VAST) || this.check(TokenType.TYPE_FLOAT) || this.check(TokenType.TYPE_STR) || this.check(TokenType.TYPE_BOOL) || this.check(TokenType.NULL) || this.check(TokenType.IDENTIFIER) || this.check(TokenType.CONST_IDENT)) {
                    var alloc_tok: Token = this.current();
                    this.advance();
                    alloc_node.value = alloc_tok.value;
                } else {
                    mocha_error("Parse error", "Expected type after 'alloc'");
                };
                this.expect(TokenType.LBRACKET, "Expected '[' after type in alloc");
                alloc_node.left = this.parse_expression();
                this.expect(TokenType.RBRACKET, "Expected ']'");
                if (this.check(TokenType.LBRACKET)) {
                    this.advance();
                    alloc_node.right = this.parse_expression();
                    this.expect(TokenType.RBRACKET, "Expected ']'");
                };
                return alloc_node;
            case TokenType.LAMBDA:
                return this.parse_lambda();
            case TokenType.AWAIT:
                this.advance();
                var await_node: ASTNode = this.make_node("AwaitExpr");
                await_node.left = this.parse_expression();
                return await_node;
            case TokenType.LPAREN:
                this.advance();
                var paren_first: ASTNode = this.parse_expression();
                if (this.check(TokenType.COMMA)) {
                    var tuple_node: ASTNode = this.make_node("TupleLiteral");
                    tuple_node.children.push(paren_first);
                    while (this.pair(TokenType.COMMA)) {
                        tuple_node.children.push(this.parse_expression());
                    };
                    this.expect(TokenType.RPAREN, "Expected ')' to close tuple");
                    return tuple_node;
                };
                this.expect(TokenType.RPAREN, "Expected ')' to close grouped expression");
                return paren_first;
            case TokenType.LBRACKET:
                this.advance();
                if (this.check(TokenType.RBRACKET)) {
                    this.advance();
                    return this.make_node("ArrayLiteral");
                };
                var bracket_first: ASTNode = this.parse_expression();
                var has_if: bool = false;
                var cond_expr: ASTNode = this.make_node("NullLiteral"); var pre_else: ASTNode = this.make_node("NullLiteral"); var has_pre_else: bool = false;
                if (this.check(TokenType.IF)) {
                    this.advance();
                    cond_expr = this.parse_expression();
                    has_if = true;
                    if (this.check(TokenType.ELSE)) { this.advance(); pre_else = this.parse_expression(); has_pre_else = true; };
                };
                if (this.check(TokenType.FOR)) {
                    this.advance();
                    this.expect(TokenType.EACH, "Expected 'each' after 'for' in comprehension");
                    var comp_var_tok: Token = this.expect(TokenType.IDENTIFIER, "Expected variable name");
                    this.expect(TokenType.IN, "Expected 'in' after variable name");
                    var iter_expr: ASTNode = this.parse_expression();
                    this.expect(TokenType.RBRACKET, "Expected ']' to close comprehension");
                    var lc_node: ASTNode = this.make_node("ListComprehension");
                    lc_node.left = bracket_first;
                    lc_node.value = comp_var_tok.value;
                    lc_node.right = iter_expr;
                    if (has_if) {
                        lc_node.condition = cond_expr;
                        if (has_pre_else) { lc_node.else_body.push(pre_else); };
                    };
                    return lc_node;
                };
                var arr_node: ASTNode = this.make_node("ArrayLiteral");
                arr_node.children.push(bracket_first);
                while (this.pair(TokenType.COMMA)) {
                    arr_node.children.push(this.parse_expression());
                };
                this.expect(TokenType.RBRACKET, "Expected ']' to close array literal");
                return arr_node;
            case TokenType.LT:
                this.advance();
                var set_node: ASTNode = this.make_node("SetLiteral");
                if (this.check(TokenType.GT) == false) {
                    set_node.children.push(this.parse_primary());
                    while (this.pair(TokenType.COMMA)) {
                        if (this.check(TokenType.GT)) { break; };
                        set_node.children.push(this.parse_primary());
                    };
                };
                this.expect(TokenType.GT, "Expected '>' to close set literal");
                return set_node;
            case TokenType.LBRACE:
                this.advance();
                var dict_node: ASTNode = this.make_node("DictLiteral");
                if (this.check(TokenType.RBRACE) == false) {
                    dict_node.children.push(this.parse_expression());
                    this.expect(TokenType.COLON, "Expected ':' after dict key");
                    dict_node.children.push(this.parse_expression());
                    while (this.pair(TokenType.COMMA)) {
                        if (this.check(TokenType.RBRACE)) { break; };
                        dict_node.children.push(this.parse_expression());
                        this.expect(TokenType.COLON, "Expected ':' after dict key");
                        dict_node.children.push(this.parse_expression());
                    };
                };
                this.expect(TokenType.RBRACE, "Expected '}' to close dict literal");
                return dict_node;
            default:
                this.parse_error("Expected an expression. Got: " + tok.value);
                return this.make_node("Unknown");
        };
    };

    function collect_doc() -> str {
        var text: str = "";
        var first: bool = true;
        while (this.check(TokenType.DOC_COMMENT)) {
            var dtok: Token = this.current();
            this.advance();
            if (first) {
                text = dtok.value;
                first = false;
            } else {
                text = text + "\n" + dtok.value;
            };
        };
        return text;
    };

    function parse() -> ASTNode {
        var prog: ASTNode = this.make_node("Program");
        var done: bool = this.check(TokenType.EOF);
        while (!done) {
            var doc: str = this.collect_doc();
            var stmt: ASTNode = this.parse_statement();
            if (stmt.kind == "FunctionDecl" || stmt.kind == "ClassDecl") {
                stmt.doc_text = doc;
            };
            prog.children.push(stmt);
            done = this.check(TokenType.EOF);
        };
        return prog;
    };
};
function probe_tests(didLoad) -> null {
    var lx: Lexer = Lexer("function f(a: int) -> int { return a; };");
    var toks: Token[] = lx.tokenise();
    var ps: Parser = Parser(toks);
    var prog: ASTNode = ps.parse();
    var fn: ASTNode = prog.children[0];
    print(fn.value, newLine=true);
    print(fn.type_str, newLine=true);
    print(fn.params[0].value, newLine=true);
    print(fn.params[0].type_str, newLine=true);
    var sm: ScopeManager = ScopeManager();
    sm.declareSimple("a", fn.params[0].type_str);
    var enc_s: str = sm.lookupEncoded("a");
    print(enc_s, newLine=true);
    print(sm.decodeField(enc_s, 0), newLine=true);
    print(sm.lookupType("a"), newLine=true);
};