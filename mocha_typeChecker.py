# ============================================================
# Mocha Type Checker v1.0
# mocha_typeChecker.py
#
# Walks the AST and verifies:
#
#   ── Core Checks ────────────────────────────────────────────
#   - Variables declared before use, never redeclared in scope
#   - Types match on assignments, declarations, and returns
#   - No implicit coercion (Mocha is strict — only int/vast/
#     float/Complex intermix in arithmetic)
#   - Constants never reassigned or mutated (incl. via mutating
#     array/set methods: push, pop, insert, delete, etc.)
#   - Function overloading prohibited — duplicate top-level
#     function names raise a compile error showing both sigs
#   - Exactly one 'didLoad' entry point required
#   - Too many arguments to a function, method or constructor
#     is an error (extra arguments would be silently dropped)
#   - Unreachable code after return/break/continue is an error
#   - Class instances and File/StringBuilder/HashTable handles
#     are move-only: aliasing one into another variable is an
#     error. Arrays of File/StringBuilder/HashTable are rejected
#   - A dict cannot be stored inside itself
#
#   ── Operators ──────────────────────────────────────────────
#   - Arithmetic (+ - * / %): numeric-only, tag types blocked,
#     str + str allowed (concat), Complex promotes over all
#   - Comparison (< > <= >=): tag types blocked (unordered,
#     unlike Python Enum), types must match or both numeric
#   - Equality (== !=): strict type match, null always allowed
#   - Logical (&& ||): strict bool only, no truthy coercion
#   - Bitwise (& | ^ << >>): int/vast only
#   - Unary (! - ~): bool/numeric/int-vast respectively
#   - Increment/decrement (++ --): int/vast only
#   - Compile-time division-by-zero detection on literals
#
#   ── Types & Casts ──────────────────────────────────────────
#   - int(x)/float(x)/str(x) casts validated (bool→numeric and
#     str→numeric direct casts rejected; routes to .toInt()/
#     .toFloat() from mocha-string instead)
#   - Tuple types are homogeneous and fixed-size: (T, N)
#   - 3D+ arrays rejected (2D max; suggests a class instead)
#   - str fields/vars can never be null
#   - Complex(a, b) takes at most 2 numeric arguments, and
#     Complex is immutable (assigning to .real/.imag is an error)
#
#   ── Collections ────────────────────────────────────────────
#   - Array literals: element type consistency, empty-array
#     inference, 1D/2D index type + bounds-shape checking
#   - Tuple literals/access: homogeneity, '#' index range check
#   - Set literals/methods: element type consistency, has/
#     insert/delete/union/intersect/xor/rel_diff/min/max/retype
#     (min/max blocked for set<bool> — unordered)
#   - Dict literals/methods: str-only keys, length/has/allKeys/
#     allValues/jsonify/remove/clean/merge (incl. override=
#     kwarg check)/copy. Values are untyped ("any"); arrays are
#     allowed as values
#   - HashTable: put/get/has/size/keys/values/remove/clear/free
#   - str methods: charAt/substring (str), toInt (int), toFloat
#     (float), dictify (parses JSON text into a dict)
#   - 2D array .occs() requires explicit row= or col= kwarg
#
#   ── Control Flow ───────────────────────────────────────────
#   - if/while/do-while/for conditions must be bool (no
#     truthy/falsy coercion anywhere)
#   - for-each over arrays, dicts (untyped), and sets (typed
#     via SetIterable, 'for each x in <s>')
#   - match: requires a 'default' case; 'when' guards must be
#     bool; bound pattern identifiers scoped per-case
#   - break/continue tracked via loop_depth, rejected outside
#     loops; rethrow tracked via rescue_depth
#   - return type matches enclosing function; has_return()
#     walks if/else, match (all-cases-return-or-break + default
#     required), and intentionally never trusts while bodies
#     (halting-problem dodge — always requires a trailing
#     return after a while loop)
#   - try/rescue: scoped try/rescue bodies, optional exception
#     binding declared as str in rescue scope; fail requires a
#     str message
#
#   ── Classes & OOP ──────────────────────────────────────────
#   - Two-pass class checking: fields/methods declared first
#     (so methods can forward-reference each other), then
#     bodies checked
#   - Multiple inheritance: diamond detection for both fields
#     (hard error — ambiguous memory layout, must rename) and
#     methods (soft — logged to diamond_conflicts, resolved by
#     qualified call Class.obj.method() or left to codegen's
#     parent-precedence fallback)
#   - Visibility enforcement: private (current class only),
#     protected (class or subclass only) and local (declaring
#     file only) field/method access
#   - Interface conformance: missing methods get a hint with
#     the exact signature to paste in; mismatched return type,
#     param count, or param types each get a specific error
#   - 'this' validated: only inside a class, never in a shared
#     (static) method
#   - extend (primitive/stdlib type extension methods) checked
#     in their own scope with 'this' bound to the extended type
#
#   ── Calls & Dispatch ───────────────────────────────────────
#   - Lambda type inference: params scoped, declared return
#     type checked against body if present; call sites return
#     "unknown" (codegen infers concretely — see gen_function_call)
#   - Module alias calls (import ... as alias) resolved via
#     "alias.func" symbol lookup
#   - Diamond-conflict calls flagged at the call site with both
#     candidate parents named in the error
#   - Per-type method return inference for dict / HashTable /
#     set<T> / str / tag (.name() only) before falling through
#     to general symbol lookup (qualified "Type.method" then
#     bare name)
#
# ============================================================

from mocha_ast import *
import sys

# ============================================================
# TYPE CHECKER ERROR
# ============================================================

class MochaTypeError(Exception):
    def __init__(self, message, line=0, col=0):
        loc = f" at line {line}, col {col}" if line else ""
        super().__init__(f"MochaTypeError{loc}: {message}")

class MochaCompileError(Exception):
    def __init__(self, message, line=0, col=0):
        loc = f" at line {line}, col {col}" if line else ""
        super().__init__(f"MochaCompileError{loc}: {message}")


# ============================================================
# SYMBOL TABLE
#
# A symbol table is like a dictionary that tracks every
# variable, function and class the type checker has seen.
# It has "scopes" - when you enter a function or block,
# a new inner scope is pushed. When you leave, it's popped.
#
# Example:
#   global scope: { MAX: int, add: function }
#     function scope: { a: int, b: int }
#
# Looking up a variable searches from innermost to outermost!
# ============================================================

class SymbolTable:

    def __init__(self):
        # Stack of scopes. Each scope is a dict of name -> info
        self.scopes = [{}]

    def push_scope(self):
        """ Enter a new block (function body, if body etc.) """
        self.scopes.append({})

    def pop_scope(self):
        """ Leave the current block """
        self.scopes.pop()

    def declare(self, name: str, type_: str,
                is_const=False, is_function=False,
                is_class=False, visibility="public", file=None):
        """
        Declare a new name in the CURRENT scope.
        Raises error if already declared in this scope.
        """
        current = self.scopes[-1]
        if name in current and str(current[name].get("file") or "").startswith("mchi:"):
            del current[name]  # an imported local helper never blocks a file's own declaration
        if name in current:
            raise MochaTypeError(
                f"'{name}' is already declared in this scope."
                f"Mocha prohibits variable redeclaration."
            )
        current[name] = {
            "type":        type_,
            "is_const":    is_const,
            "is_function": is_function,
            "is_class":    is_class,
            "visibility":  visibility,
            "file":        file,
        }

    def lookup(self, name: str) -> dict:
        """
        Find a name by searching from innermost scope outward.
        Returns the symbol info dict or raises an error.
        """
        for scope in reversed(self.scopes):
            if name in scope:
                return scope[name]
        raise MochaTypeError(
            f"'{name}' is not declared. "
            f"Did you forget 'var {name}: type = value;'?"
        )

    def lookup_safe(self, name: str):
        """ Like lookup but returns None instead of raising """
        for scope in reversed(self.scopes):
            if name in scope:
                return scope[name]
        return None

# ============================================================
# TYPE CHECKER
# ============================================================

class TypeChecker:

    # Types that can be used in arithmetic
    NUMERIC_TYPES = {"int", "float", "vast", "Complex"}

    # Types that support comparison
    COMPARABLE_TYPES = {"int", "float", "str", "vast"}

    # All primitive types
    PRIMITIVE_TYPES = {"int", "float", "str", "bool", "null", "vast"}

    def __init__(self):
        self.symbols        = SymbolTable()
        self.current_file   = None
        self.current_class  = None
        self.current_return = None
        self.errors         = []
        self.inheritance    = {}
        self.loop_depth     = 0
        self.class_nodes    = {}
        self.diamond_conflicts = {}
        self.interface_methods = {}
        self.tag_types = set()
        self.function_nodes = {}   # function name -> its FunctionDecl (for argument count checks)

        # Pre-declare built-in functions
        self.symbols.declare("print", "null", is_function=True)
        self.symbols.declare("sort", "null", is_function=True)

        self.symbols.declare("tell", "str", is_function=True)

        self.symbols.declare("open",   "File", is_function=True)
        self.symbols.declare("exists", "bool", is_function=True)

        #New Constructs
        self.symbols.declare("StringBuilder", "StringBuilder", is_class=True)
        self.symbols.declare("Complex", "Complex", is_class=True)
        self.symbols.declare("File", "File", is_class=True)
        self.symbols.declare("HashTable", "HashTable", is_class=True)

        self.try_depth    = 0
        self.rescue_depth = 0

    # -------------------------------------------------------
    # Error collection
    # Collect ALL errors so user sees everything at once,
    # not just the first error like most beginner compilers (and sadly Python too LoL)!
    # -------------------------------------------------------

    def error(self, message: str, node=None):
        line = getattr(node, 'line', 0)
        col  = getattr(node, 'col', 0)
        self.errors.append(MochaTypeError(message, line, col))

    def compile_error(self, message: str, node=None):
        line = getattr(node, 'line', 0)
        col  = getattr(node, 'col', 0)
        self.errors.append(MochaCompileError(message, line, col))

    # -------------------------------------------------------
    # Type compatibility helpers
    # -------------------------------------------------------

    def types_compatible(self, expected: str, actual: str) -> bool:
        """
        Are these two types compatible?
        Mocha has NO implicit coercion so this is strict!
        The only exception is int/float can mix in arithmetic.
        """
        if expected == actual:
            return True

        # Allow unknown comes from lambda calls and any type of dict access
        if actual in ("unknown", "any") or expected in ("unknown", "any"):
            return True
        
        # float cannot be assigned to vast or int (would silently truncate)
        if expected in ("vast", "int") and actual == "float":
            return False

        # vast cannot be assigned to int (would silently truncate)  
        if expected == "int" and actual == "vast":
            return False
        
        # int and float are compatible with each other
        # Directional numeric compatibility:
        # int → vast → float → Complex (upward only)
        # Reversed direction (downward) would truncate or lose imaginary part
        NUMERIC_RANK = {"int": 0, "vast": 1, "float": 2, "Complex": 3}
        if expected in NUMERIC_RANK and actual in NUMERIC_RANK:
            if NUMERIC_RANK[actual] <= NUMERIC_RANK[expected]:
                return True
            return False
        
        # anything can be null if it's not a primitive
        if actual == "null" and expected not in self.PRIMITIVE_TYPES:
            return True
        if expected == "null" and actual not in self.PRIMITIVE_TYPES:
            return True
        # Array compatibility: element types must be compatible
        exp_elem = self.extract_element_type(expected)
        act_elem = self.extract_element_type(actual)
        if exp_elem is not None and act_elem is not None:
            return self.types_compatible(exp_elem, act_elem)
        
        # Tuple compatibility
        if expected.startswith("(") and actual.startswith("("):
            def parse_tuple_type(t):
                inner = t[1:-1].strip()
                parts = [p.strip() for p in inner.rsplit(",", 1)]
                if len(parts) == 2 and parts[1].isdigit():
                    return (parts[0], int(parts[1]))  # (type, count)
                else:
                    return (parts[0], None)  # (type, unknown count)
            
            exp_type, exp_count = parse_tuple_type(expected)
            act_type, act_count = parse_tuple_type(actual)
            
            # Types must match
            if not self.types_compatible(exp_type, act_type):
                return False
            # Counts must match if both known
            if exp_count is not None and act_count is not None:
                return exp_count == act_count
            return True
        
        # set types
        if expected.startswith("set<") and actual.startswith("set<"):
            return True
        if expected.startswith("set<") and actual == "set<unknown>":
            return True  # empty literal assigned to typed set
        
        if expected == "dict" and actual == "dict":
            return True
        
        return False #default

    def result_type_of_op(self, op: str,
                           left: str, right: str, node=None) -> str:
        """
        Given an operator and two types, what type does
        the result have? Also validates whether the operation is legal!
        """

        # Complex promotion — wins over everything in arithmetic
        if left == "Complex" or right == "Complex":
            if op in ("+", "-", "*", "/"):
                return "Complex"
            else:
                self.error(f"Operator '{op}' not supported for Complex", node)
                return "Complex"

        # Arithmetic: + - * /
        if op in ("+", "-", "*", "/", "%"):

            if left in self.tag_types or right in self.tag_types:
                self.error(
                    f"Arithmetic on tag types is not allowed. "
                    f"Tags are not integers. Use match() for tag logic.", node
                )
                return "int"

            # String concatenation with +
            if op == "+" and left == "str" and right == "str":
                return "str"

            if left not in self.NUMERIC_TYPES:
                self.error(
                    f"Cannot use '{op}' on type '{left}'. "
                    f"Arithmetic requires int or float", node
                )
                return "int"

            if right not in self.NUMERIC_TYPES:
                self.error(
                    f"Cannot use '{op}' on type '{right}'. "
                    f"Arithmetic requires int or float", node
                )
                return "int"

            #Precedence
            if left == "float" or right == "float":
                return "float"
            if left == "vast" or right == "vast":
                return "vast"
            return "int"

        # Comparison: < > <= >=
        if op in ("<", ">", "<=", ">="):
            if left in self.tag_types or right in self.tag_types:
                self.error(
                    f"Tag types cannot be ordered."
                    f"They are not ints underneath like Python's Enum"
                    f"Use '==' or '!=' for tag comparison.", node
                )
                return "bool"
            elif left not in self.COMPARABLE_TYPES:
                self.error(
                    f"Cannot compare type '{left}' with '{op}'", node
                )
            if left != right and not (
                left in self.NUMERIC_TYPES and right in self.NUMERIC_TYPES
            ):
                self.error(
                    f"Cannot compare '{left}' with '{right}'. "
                    f"Types must match for comparison", node
                )
            return "bool"

        if op in ("==", "!="):
            if left != right and not (
                left in self.NUMERIC_TYPES
                and right in self.NUMERIC_TYPES
            ) and not (left == "null" or right == "null"):
                self.error(
                    f"Cannot compare '{left}' with '{right}'. "
                    f"Type coercion is prohibited in Mocha", node
                )
            return "bool"

        # Logical: && ||
        if op in ("&&", "||"):
            if left != "bool":
                self.error(
                    f"Left side of '{op}' must be bool, got '{left}'", node
                )
            if right != "bool":
                self.error(
                    f"Right side of '{op}' must be bool, got '{right}'", node
                )
            return "bool"
        
        # Bitwise binary: & | ^ << >>
        if op in ("&", "|", "^", "<<", ">>"):
            if left not in ("int", "vast"):
                self.error(
                    f"Bitwise operator '{op}' requires int or vast, got '{left}'", node
                )
            if right not in ("int", "vast"):
                self.error(
                    f"Bitwise operator '{op}' requires int or vast, got '{right}'", node
                )
            if left == "vast" or right == "vast":
                return "vast"
            return "int"

        return "unknown"

    # -------------------------------------------------------
    # Expression type inference
    # Given an expression node, returns its type as a string
    # -------------------------------------------------------

    def check_expr(self, node: Node) -> str:
        """
        Returns the type of an expression.
        This is the heart of the type checker!
        """

        if isinstance(node, IntLiteral):
            return "int"

        if isinstance(node, FloatLiteral):
            return "float"

        if isinstance(node, ComplexLiteral):
            return "Complex"

        if isinstance(node, StrLiteral):
            return "str"

        if isinstance(node, BoolLiteral):
            return "bool"

        if isinstance(node, NullLiteral):
            return "null"
        
        if isinstance(node, DictLiteral):
            return self.check_dict_literal(node)

        if isinstance(node, Identifier):
            return self.check_identifier(node)

        if isinstance(node, MemberAccess):
            return self.check_member_access(node)

        if isinstance(node, BinaryOp):
            return self.check_binary_op(node)

        if isinstance(node, UnaryOp):
            return self.check_unary_op(node)

        if isinstance(node, PostIncrement):
            return self.check_increment(node)

        if isinstance(node, PreIncrement):
            return self.check_increment(node)
        
        if isinstance(node, PreDecrement):
            return self.check_increment(node)

        if isinstance(node, TypeCast):
            return self.check_type_cast(node)

        if isinstance(node, FunctionCall):
            return self.check_function_call(node)

        if isinstance(node, LambdaExpr):
            self.symbols.push_scope()
            
            # Register lambda params into the new scope
            for param in node.params:
                self.symbols.declare(param.name, param.type)
            
            if node.return_type and node.return_type != "null":
                body_type = self.check_expr(node.body)
                if body_type != "unknown" and not self.types_compatible(node.return_type, body_type):
                    self.error(
                        f"Lambda return type mismatch: declared '{node.return_type}' "
                        f"but body evaluates to '{body_type}'",
                        node
                    )
            
            self.symbols.pop_scope()
            return "lambda"

        """ These have been abandoned. START """
        if isinstance(node, AwaitExpr):
            return self.check_expr(node.value)
        """ END """
        
        if isinstance(node, ArrayLiteral):
            return self.check_array_literal(node)

        if isinstance(node, IndexAccess):
            return self.check_index_access(node)
        
        if isinstance(node, Index2DAccess):
            return self.check_index2d_access(node)

        if isinstance(node, RowSlice):
            obj_type = self.check_expr(node.obj)
            elem = self.extract_element_type(obj_type)
            return elem if elem else "unknown"

        if isinstance(node, ColSlice):
            obj_type = self.check_expr(node.obj)
            elem = self.extract_element_type(obj_type)
            return elem if elem else "unknown"

        if isinstance(node, TupleLiteral):
            return self.check_tuple_literal(node)

        if isinstance(node, TupleAccess):
            return self.check_tuple_access(node)
        
        if isinstance(node, SetLiteral):
            return self.check_set_literal(node)

        if isinstance(node, SetIterable):
            return self.check_expr(node.set_expr)
        
        if isinstance(node, LibQualifiedCall):
            lib_key = f"{node.source}.{node.method}"
            sym = self.symbols.lookup_safe(lib_key)
            if sym:
                return sym["type"]
            return "unknown"

        if isinstance(node, AllocArray):
            size_type = self.check_expr(node.size_expr)
            if size_type != "int":
                self.error(f"alloc size must be int, got '{size_type}'", node)
            if node.size_expr2 is not None:
                size2_type = self.check_expr(node.size_expr2)
                if size2_type != "int":
                    self.error(f"alloc size must be int, got '{size2_type}'", node)
                return f"{node.elem_type}[][]"
            return f"{node.elem_type}[]"
        
        if isinstance(node, ListComprehension):
            # Check iterable is an array
            iter_type = self.check_expr(node.iterable)
            if "[" not in iter_type and iter_type != "str":
                self.error(f"List comprehension source must be an array, got '{iter_type}'", node)

            # Infer element type from iterable
            # int[] -> int, float[] -> float etc.
            if "[" in iter_type:
                elem_type = iter_type[:iter_type.index("[")]
            else:
                elem_type = "str"
            node.src_elem_type = elem_type

            # Register loop variable in a temporary scope
            self.symbols.push_scope()
            self.symbols.declare(node.var_name, elem_type)

            # Check the transform expression
            expr_type = self.check_expr(node.expr)
            node.elem_type = expr_type

            # Check condition if present
            if node.condition is not None:
                cond_type = self.check_expr(node.condition)
                if cond_type != "bool":
                    self.error(f"List comprehension condition must be bool, got '{cond_type}'", node)

             # NEW — check else_expr if present
                if hasattr(node, 'else_expr') and node.else_expr is not None:
                    else_type = self.check_expr(node.else_expr)
                    if else_type != expr_type:
                        self.error(f"List comprehension else branch type '{else_type}' must match then branch type '{expr_type}'", node)
            
            self.symbols.pop_scope()

            # Return array type of the expression type
            return f"{expr_type}[]"
        
        if isinstance(node, TagAccess):
            key = f"{node.tag_name}.{node.member_name}"
            sym = self.symbols.lookup_safe(key)
            if sym is None:
                self.error(
                    f"'{node.member_name}' is not a member of tag '{node.tag_name}'",
                    node
                )
                return "unknown"
            return sym["type"]  # returns the tag type e.g. "TokenType"
        
        return "unknown"

    def check_identifier(self, node: Identifier) -> str:
        """
        Look up a variable name and return its type.
        """
        if node.name == "this":
            if self.current_class is None:
                self.error("'this' used outside of a class", node)
                return "unknown"
            if getattr(self, 'current_shared', False):
                self.error("'this' cannot be used in a shared method", node)
                return "unknown"
            return self.current_class

        symbol = self.symbols.lookup_safe(node.name)
        if symbol is None:
            self.error(
                f"'{node.name}' is not declared. "
                f"Did you forget 'var {node.name}: type = value;'?", node
            )
            return "unknown"
        return symbol["type"]

    def check_member_access(self, node: MemberAccess) -> str:
        obj_type = self.check_expr(node.obj)

        # If inner chain already failed, don't silently propagate unknown
        if obj_type == "unknown":
            return "unknown"
    
        # Dict built-in properties and methods
        if obj_type == "dict":
            if node.member == "length":
                return "int"
            if node.member in ("remove", "clean"):
                return "null"
            if node.member == "has":
                return "bool"
            if node.member == "allKeys":
                return "str[]"
            if node.member == "allValues":
                return "str[]"
            if node.member == "jsonify":
                return "str"
            if node.member == "merge":
                return "dict"
            if node.member == "copy":
                return "dict"
            self.error(
                f"'.{node.member}' is not a method on dict. "
                f"Available: .length, .has, .allKeys, .allValues, .jsonify, .remove, .clean, .merge, .copy",
                node
            )
            return "unknown"
        
        # Array and string built-in properties
        if node.member == "length":
            if obj_type == "str":
                return "int"
            if self.extract_element_type(obj_type) is None:
                self.error(f"'.length' used on non-array type '{obj_type}'", node)
            return "int"
        
        if node.member in ("rows", "cols"):
            # Must be a 2D array type
            elem = self.extract_element_type(obj_type)
            if elem is None or self.extract_element_type(elem) is None:
                self.error(f"'.{node.member}' used on non-2D-array type '{obj_type}'", node)
            return "int"

        if node.member in ("push", "pop"):
            if self.extract_element_type(obj_type) is None:
                self.error(f"'.{node.member}()' used on non-array type '{obj_type}'", node)
            return "null"
        if node.member in ("resize", "drop"):
            return "null"
        
        # occs — count occurrences
        if node.member == "occs":
            if obj_type == "dict":
                self.error(f"'.occs()' is not supported on dict", node)
            return "int"
        
        # Set built-ins
        if obj_type.startswith("set<"):
            if node.member == "size":
                return "int"
            if node.member in ("insert", "delete", "clean", "negate", "retype"):
                return "null"
            if node.member == "has":
                return "bool"
            if node.member in ("subset", "superset"):
                return "bool"
            if node.member in ("union", "intersect", "xor", "rel_diff"):
                return obj_type  # returns same set type
            if node.member in ("min", "max"):
                inner = obj_type[4:-1]  # extract from set<int>
                if inner == "bool":
                    self.error("min()/max() not defined for set<bool> — bools are unordered", node)
                if inner not in ("int", "float", "vast", "str"):
                    self.error(f"min()/max() not supported for set<{inner}>", node)
                return inner  # min/max returns the element type
            if node.member in ("jaccard", "dice", "overlap"):
                return "float"
            self.error(
                f"'.{node.member}' is not a method on set. "
                f"Available: .size, .has, .insert, .delete, .clean, .negate, .retype, .union, .intersect, .xor, .rel_diff, .subset, .superset, .min, .max, .jaccard, .dice, and .overlap",
                node
            )
            return "unknown"
        
        # String built-ins
        if obj_type == "str":
            if node.member == "length":
                return "int"
            if node.member == "charAt":
                return "str"
            if node.member == "substring":
                return "str"
            
        # Complex properties
        if node.member in ("real", "imag"):
            if obj_type == "Complex":
                return "float"
            else:
                self.error(
                    f"Property '.{node.member}' does not exist on type '{obj_type}'. "
                    f"'.real' and '.imag' are properties of Complex only.",
                    node
                )
                return "unknown"
        
        # Hashtable built-ins
        if obj_type == "HashTable":
            if node.member in ("put", "remove", "clear", "free"):
                return "null"
            if node.member == "get":
                return "unknown"
            if node.member == "has":
                return "bool"
            if node.member == "size":
                return "int"
            if node.member in ("keys", "values"):
                return "str[]"
            return "unknown"

        # Tag built-ins (values only: Tag.MEMBER access on the type itself falls through to lookup)
        is_tag_type_access = isinstance(node.obj, Identifier) and node.obj.name == obj_type
        if obj_type in self.tag_types and not is_tag_type_access:
            if node.member == "name":
                return "str"
            self.error(
                f"'.{node.member}' is not a method on tag type '{obj_type}'. "
                f"Available: .name()",
                node
            )
            return "unknown"
        
        # Module alias constant/variable: m.PI (obj is an import alias, not a value)
        if obj_type == "module" and isinstance(node.obj, Identifier):
            alias = node.obj.name
            sym = self.symbols.lookup_safe(f"{alias}.{node.member}")
            if not sym:
                # libraries register constants under their plain name; accept only consts
                plain = self.symbols.lookup_safe(node.member)
                if plain and plain.get("is_const"):
                    sym = plain
            if sym:
                return sym["type"]
            self.error(f"'{alias}' has no member '{node.member}'", node)
            return "unknown"
        
        #Lookup
        symbol, found_in = self.lookup_member(obj_type, node.member)

        if symbol:
            visibility = symbol.get("visibility", "public")

            if visibility == "private":
                if self.current_class != found_in:
                    self.error(
                        f"'{node.member}' is private to '{found_in}' "
                        f"and cannot be accessed from outside", node
                    )

            elif visibility == "protected":
                if self.current_class is None or \
                found_in is None or               \
                (self.current_class != found_in and \
                    not self.is_subclass_of(self.current_class, found_in)):
                    self.error(
                        f"'{node.member}' is protected in '{found_in}' "
                        f"and cannot be accessed from '{self.current_class or 'global scope'}'", node
                    )

            return symbol["type"]
        # only error if it's a known type — unknown type means we already errored upstream
        if obj_type not in ("unknown",):
            self.error(
                f"'.{node.member}' is not a method or property on '{obj_type}'", node
            )
        return "unknown"
    
    def class_chain(self, start: str):
        """The class and all its ancestors, depth-first in declaration order (every parent, not only the first)"""
        all_parents = getattr(self, 'all_parents', {})
        order = []
        seen = set()

        def walk(current):
            if not current or current in seen:
                return
            seen.add(current)
            order.append(current)
            parents = all_parents.get(current)
            if parents is None:
                single = self.inheritance.get(current)
                parents = [single] if single else []
            for parent in parents:
                walk(parent)

        walk(start)
        return order

    def lookup_member(self, obj_type: str, member: str):
        """Look up a field/method, walking up ALL parents (depth-first, declaration order)"""
        all_parents = getattr(self, 'all_parents', {})
        seen = set()

        def walk(current):
            if not current or current in seen:
                return None, None
            seen.add(current)
            symbol = self.symbols.lookup_safe(f"{current}.{member}")
            if symbol:
                return symbol, current  # returns (symbol, class_it_was_found_in)
            parents = all_parents.get(current)
            if parents is None:
                single = self.inheritance.get(current)
                parents = [single] if single else []
            for parent in parents:
                found = walk(parent)
                if found[0]:
                    return found
            return None, None

        return walk(obj_type)
    
    def op_name(self, op: str) -> str:
        return {
            "+": "add",
            "-": "sub",
            "*": "mul",
            "/": "div",
            "%": "mod",
            "==": "eq",
            "!=": "ne",
            "<": "<",
            ">": ">",
            "<=": "<=",
            ">=": ">=",
            "&&": "and",
            "||": "or",
            "&":  "bit_and",
            "|":  "bit_or",
            "^":  "bit_xor",
            "<<": "bit_shl",
            ">>": "bit_shr",
        }[op]

    def check_binary_op(self, node: BinaryOp) -> str:
        left_type  = self.check_expr(node.left)
        right_type = self.check_expr(node.right)
        # Compile-time division by zero check
        if node.op in ("/", "%"):
            if isinstance(node.right, (IntLiteral, FloatLiteral)):
                if node.right.value == 0:
                    self.error("Dividing by zero is prohibited.", node)
        
        # Complex promotion — any arithmetic with Complex → Complex
        if left_type == "Complex" or right_type == "Complex":
            if node.op in ("+", "-", "*", "/"):
                node.op_kind = f"complex_{self.op_name(node.op)}"
                node.inferred_type = "Complex"
                return "Complex"
            else:
                self.error(f"Operator '{node.op}' not supported for Complex", node)

        result_type = self.result_type_of_op(node.op, left_type, right_type, node)
        node.inferred_type = result_type

        # Assign op_kind based on type + op
        if node.op in ("+", "-", "*", "/", "%"):
            if result_type == "float":
                node.op_kind = f"float_{self.op_name(node.op)}"
            elif result_type == "vast":
                node.op_kind = f"vast_{self.op_name(node.op)}"
            elif result_type == "str":
                node.op_kind = "string_concat"
            else:
                node.op_kind = f"int_{self.op_name(node.op)}"

        elif node.op in ("==", "!="):
            if left_type == "str" and right_type == "str":
                node.op_kind = f"str_{self.op_name(node.op)}"
            elif left_type == "bool" or right_type == "bool":
                node.op_kind = f"bool_{self.op_name(node.op)}"
            elif left_type == "float" or right_type == "float":
                node.op_kind = f"float_{self.op_name(node.op)}"
            elif left_type == "vast" or right_type == "vast":
                node.op_kind = f"vast_{self.op_name(node.op)}"
            else:
                node.op_kind = f"int_{self.op_name(node.op)}"

        elif node.op in ("<", ">", "<=", ">="):
            if left_type == "float" or right_type == "float":
                node.op_kind = f"float_{self.op_name(node.op)}"
            elif left_type == "vast" or right_type == "vast":
                node.op_kind = f"vast_{self.op_name(node.op)}"
            elif left_type == "str" or right_type == "str":
                node.op_kind = f"str_{self.op_name(node.op)}"
            else:
                node.op_kind = f"int_{self.op_name(node.op)}"

        elif node.op in ("&&", "||"):
            node.op_kind = f"{result_type}_{self.op_name(node.op)}"
        
        elif node.op in ("&", "|", "^", "<<", ">>"):
            if left_type == "vast" or right_type == "vast":
                node.op_kind = f"vast_{self.op_name(node.op)}"
            else:
                node.op_kind = f"int_{self.op_name(node.op)}"
        
        return result_type

    def check_unary_op(self, node: UnaryOp) -> str:
        right_type = self.check_expr(node.right)

        if node.op == "!":
            if right_type != "bool":
                self.error(
                    f"'!' requires bool, got '{right_type}'", node
                )
            return "bool"

        if node.op == "-":
            if right_type not in self.NUMERIC_TYPES:
                self.error(
                    f"Unary '-' requires int or float, got '{right_type}'", node
                )
            return right_type

        if node.op == "~":
            if right_type not in ("int", "vast"):
                self.error(
                    f"'~' requires int or vast, got '{right_type}'", node
                )
            return right_type

        return "unknown"

    def check_increment(self, node) -> str:
        """
        i++, i--, ++i, --i
        Operand must be int or vast!
        """
        operand_type = self.check_expr(node.operand)
        if operand_type not in ("int", "vast"):
            self.error(
                f"'{node.op}' requires int or vast, got '{operand_type}'", node
            )
        return operand_type  # return vast if vast, int if int

    def check_type_cast(self, node: TypeCast) -> str:
        """
        int(x), float(x), str(x) etc.
        Validates if the cast makes sense.
        """
        value_type = self.check_expr(node.value)

        # Can't cast bool to number
        if value_type == "bool" and node.to_type in self.NUMERIC_TYPES:
            self.error(
                f"Cannot cast bool to {node.to_type}. "
                f"Boolean arithmetic is prohibited in Mocha!!", node
            )

        # Can't cast str to number directly
        if value_type == "str" and node.to_type in self.NUMERIC_TYPES:
            method = "toFloat()" if node.to_type == "float" else "toInt()"
            self.error(
                f"Cannot cast str to {node.to_type} directly. "
                f"Use a {method} method from mocha-string library.", node
            )

        return node.to_type

    def check_function_call(self, node: FunctionCall) -> str:
        if isinstance(node.name, Identifier):
            func_name = node.name.name
            obj_type  = None
        elif isinstance(node.name, MemberAccess):
            func_name = node.name.member
            obj_type  = self.check_expr(node.name.obj)
            # Const mutation check for array/set methods
            MUTATING_METHODS = {
                "push", "pop", "insert", "delete", "remove",
                "clean", "retype", "reverse", "sort", "occs",
                "drop", "resize", 
            }
            if func_name in MUTATING_METHODS:
                if isinstance(node.name.obj, Identifier):
                    symbol = self.symbols.lookup_safe(node.name.obj.name)
                    if symbol and symbol["is_const"]:
                        self.error(
                            f"Cannot call '{func_name}()' on constant '{node.name.obj.name}'. "
                            f"Constants are immutable in Mocha", node
                        )
        else:
            func_name = "unknown"
            obj_type  = None

        # Complex(a, b) arguments must be numbers, and at most 2 of them
        if func_name == "Complex" and obj_type is None:
            if len(node.args) > 2:
                self.error(
                    f"Complex() takes at most 2 arguments (real, imag), got {len(node.args)}",
                    node
                )
            for arg in node.args:
                arg_type = self.check_expr(arg)
                if arg_type not in ("int", "vast", "float", "unknown"):
                    self.error(
                        f"Complex() arguments must be int, vast or float, not '{arg_type}'",
                        node
                    )
        
        # Lambda invocation — pred(x) where pred is of type "lambda"
        symbol = self.symbols.lookup_safe(func_name)
        if str(symbol.get("type") if symbol else "").startswith("lambda->"):
            assert symbol is not None
            return symbol.get("type")[8:]
        if symbol and symbol.get("type") == "lambda":
            # Can't statically know return type — return "unknown" and let codegen handle it
            return "unknown"

    
        # Too many arguments to a user-defined function would be silently dropped
        if obj_type is None and func_name in self.function_nodes:
            decl = self.function_nodes[func_name]
            max_args = len([p for p in decl.params if p.name != "didLoad"])
            given = len([a for a in node.args if not isinstance(a, Assignment)])
            if given > max_args:
                self.error(
                    f"Function '{func_name}' takes at most {max_args} argument(s), got {given}",
                    node
                )

        # Too many arguments to a method would be silently dropped
        # (walks up the parent chain so inherited methods are checked too)
        if obj_type in self.class_nodes:
            found = False
            for current in self.class_chain(obj_type): # type: ignore
                if found:
                    break
                cls_node = self.class_nodes.get(current)
                if cls_node is None or not hasattr(cls_node, "body"):
                    continue
                for member in cls_node.body:
                    if isinstance(member, (FunctionDecl, MethodDecl)) and member.name == func_name:
                        max_args = len([p for p in member.params if p.name != "didLoad"])
                        given = len([a for a in node.args if not isinstance(a, Assignment)])
                        if given > max_args:
                            self.error(
                                f"Method '{obj_type}.{func_name}' takes at most {max_args} argument(s), got {given}",
                                node
                            )
                        found = True
                        break

        # Too many arguments to a constructor would be silently dropped
        # (walks up the parent chain in case the constructor is inherited)
        if obj_type is None and func_name in self.class_nodes:
            found = False
            for current in self.class_chain(func_name):
                if found:
                    break
                cls_node = self.class_nodes.get(current)
                if cls_node is None or not hasattr(cls_node, "body"):
                    continue
                for member in cls_node.body:
                    if isinstance(member, (FunctionDecl, MethodDecl)) and member.name == "constructor":
                        max_args = len([p for p in member.params if p.name != "didLoad"])
                        given = len([a for a in node.args if not isinstance(a, Assignment)])
                        if given > max_args:
                            self.error(
                                f"Constructor of '{func_name}' takes at most {max_args} argument(s), got {given}",
                                node
                            )
                        found = True
                        break

        # Diamond conflict check — unqualified call on ambiguous method
        if obj_type and obj_type != "unknown":
            conflict_key = f"{obj_type}.{func_name}"
            if conflict_key in self.diamond_conflicts:
                parents = self.diamond_conflicts[conflict_key]
                parents_str = " and ".join(parents)
                if isinstance(node.name, MemberAccess) and isinstance(node.name.obj, Identifier):
                    obj_name = node.name.obj.name
                else:
                    obj_name = "obj"
                self.error(
                    f"Method '{func_name}()' is inherited from both {parents_str}. "
                    f"Please specify parent class to prevent the Diamond Problem. "
                    f"Use {parents[0]}.{obj_name}.{func_name}() or {parents[1]}.{obj_name}.{func_name}()", node
                )

        for arg in node.args:
            if isinstance(arg, Assignment):
                continue
            # retype arg is a type name identifier, not a variable — skip typecheck
            if func_name == "retype":
                continue
            self.check_expr(arg)

        # sort(arr, reverse=<bool>) / arr.sort(reverse=<bool>)
        if func_name == "sort" and (obj_type is None or (isinstance(obj_type, str) and obj_type.endswith("[]"))):
            reverse_seen = False
            for a in node.args:
                if isinstance(a, Assignment):
                    name = a.target.name if isinstance(a.target, Identifier) else "?"
                    if name != "reverse":
                        self.error(f"sort() unknown keyword argument '{name}' (only 'reverse')", node)
                    else:
                        reverse_seen = True
                        kw_type = self.check_expr(a.value)
                        if kw_type != "bool":
                            self.error(f"sort() reverse= must be bool, got '{kw_type}'", node)
            if reverse_seen and any(
                type(a).__name__ == "LambdaExpr" for a in node.args if not isinstance(a, Assignment)
            ):
                self.error(
                    "sort() takes either a comparator or reverse=..., not both "
                    "(a comparator already decides the order)", node
                )
        
        # Module alias call: mg.greet(...) — obj_type is "module"
        if obj_type == "module" and isinstance(node.name, MemberAccess):
            if isinstance(node.name.obj, Identifier):
                alias = node.name.obj.name
                symbol = self.symbols.lookup_safe(f"{alias}.{func_name}")
                if symbol:
                    return symbol["type"]
            return "unknown"
        
        # Tag built-ins
        if obj_type in self.tag_types:
            if func_name == "name":
                return "str"
            self.error(
                f"'.{func_name}()' is not a method on tag type '{obj_type}'. "
                f"Available: .name()",
                node
            )
            return "unknown"

        # Dict method return types
        if obj_type == "dict":
            if func_name == "has":
                return "bool"
            if func_name in ("allKeys", "allValues"):
                return "str[]"
            if func_name == "jsonify":
                return "str"
            if func_name in ("remove", "clean"):
                return "null"
            if func_name == "length":
                return "int"
            if func_name == "merge":
                # check positional arg is a dict
                positional = [a for a in node.args if not isinstance(a, Assignment)]
                if len(positional) < 1:
                    self.error("merge() requires a dict argument", node)
                arg_type = self.check_expr(positional[0])
                if arg_type != "dict":
                    self.error(f"merge() argument must be dict, got '{arg_type}'", node)
                # check override= kwarg
                for a in node.args:
                    if isinstance(a, Assignment):
                        if isinstance(a.target, Identifier) and a.target.name == "override":
                            kw_type = self.check_expr(a.value)
                            if kw_type != "bool":
                                self.error(f"merge() override= must be bool, got '{kw_type}'", node)
                        else:
                            name = a.target.name if isinstance(a.target, Identifier) else "?"
                            self.error(f"merge() unknown keyword argument '{name}'", node)
                return "dict"
            if func_name == "copy":
                return "dict"
            self.error(
                f"'.{func_name}()' is not a method on dict. "
                f"Available: .length, .has, .allKeys, .allValues, .jsonify, .remove, .clean, .merge, .copy",
                node
            )
            return "unknown"
            
        # HashTable method return types
        if obj_type == "HashTable":
            if func_name in ("put", "remove", "clear", "free"):
                return "null"
            if func_name == "get":
                return "unknown"
            if func_name == "has":
                return "bool"
            if func_name == "size":
                return "int"
            if func_name in ("keys", "values"):
                return "str[]"
            return "unknown"

        # File method return types
        if obj_type == "File":
            if func_name in ("read", "readLine"):
                return "str"
            if func_name == "eof":
                return "bool"
            if func_name in ("write", "close", "free"):
                return "null"
            
        # occs on 2D array — must specify row or col
        if func_name == "occs":
            if obj_type and ("[][]" in obj_type or obj_type.endswith("[][]")):
                has_row_or_col = any(
                    isinstance(arg, Assignment) and
                    isinstance(arg.target, Identifier) and
                    arg.target.name in ("row", "col")
                    for arg in node.args
                )
                # the argument list must carry row= or col=
                if not has_row_or_col:
                    self.error(
                        "occs() on a 2D array requires a 'row=' or 'col=' argument. "
                        "Example: arr.occs(val, row=0) or arr.occs(val, col=2)", node
                    )
            return "int"
        
        # push on 2D array — row by default, col=true for column push
        if func_name == "push":
            if obj_type and ("[][]" in obj_type or obj_type.endswith("[][]")):
                positional_args = [
                    arg for arg in node.args
                    if not (isinstance(arg, Assignment) and isinstance(arg.target, Identifier))
                ]
                if len(positional_args) != 1:
                    self.error(
                        "push() on a 2D array requires exactly one data argument. "
                        "Example: matrix.push(row) or matrix.push(col, col=true)", node
                    )
                return "null"
        
        # Set method return types
        if obj_type and obj_type.startswith("set<"):
            if func_name == "has":
                return "bool"
            if func_name in ("insert", "delete", "clean", "negate"):
                return "null"
            if func_name == "retype":
                if node.args:
                    arg = node.args[0]
                    if isinstance(arg, Identifier):
                        valid_types = {"int", "float", "str", "bool", "vast"}
                        if arg.name not in valid_types:
                            self.error(
                                f"Invalid type '{arg.name}' for retype(). "
                                f"Valid types are: int, float, str, bool, vast", node
                            )
                    # return early — don't typecheck the arg as a normal expression
                return "null"
            if func_name in ("union", "intersect", "xor", "rel_diff"):
                if node.args:
                    arg_type = self.check_expr(node.args[0])
                    if arg_type != obj_type:
                        self.error(
                            f"Cannot call '{func_name}' on '{obj_type}' with '{arg_type}'. "
                            f"Both sets must be the same type. "
                            f"Use .retype() to convert first.", node
                        )
                return obj_type
            if func_name == "size":
                return "int"
            if func_name in ("min", "max"):
                inner = obj_type[4:-1]
                if inner == "bool":
                    self.error("min()/max() not defined for set<bool> — bools are unordered", node)
                if inner not in ("int", "float", "vast", "str"):
                    self.error(f"min()/max() not supported for set<{inner}>", node)
                return inner
            if func_name in ("subset", "superset"):
                if node.args:
                    arg_type = self.check_expr(node.args[0])
                    if arg_type != obj_type:
                        self.error(
                            f"Cannot call '{func_name}' on '{obj_type}' with '{arg_type}'. "
                            f"Both sets must be the same type.", node
                        )
                return "bool"
            if func_name in ("jaccard", "dice", "overlap"):
                if node.args:
                    arg_type = self.check_expr(node.args[0])
                    if arg_type != obj_type:
                        self.error(
                            f"Cannot call '{func_name}' on '{obj_type}' with '{arg_type}'. "
                            f"Both sets must be the same type.", node
                        )
                return "float"
        
        # Array copy: a new array of the same type as the receiver (a 2D .copy() does not exist)
        if func_name == "copy" and obj_type and obj_type.endswith("[]") and "[][]" not in obj_type:
            return obj_type

        #String methods
        if obj_type == "str":
            if func_name == "charAt":
                return "str"
            if func_name == "toInt":
                return "int"
            if func_name == "toFloat":
                return "float"
            if func_name == "dictify":
                return "dict"
            if func_name == "substring":
                return "str"

        #Lookup!
        if obj_type and obj_type != "unknown":
            symbol, found_in = self.lookup_member(obj_type, func_name)
            if symbol:
                visibility = symbol.get("visibility", "public")

                if visibility == "private":
                    if self.current_class != found_in:
                        self.error(
                            f"'{func_name}' is private to '{found_in}' "
                            f"and cannot be called from outside", node
                        )

                elif visibility == "protected":
                    if self.current_class is None or \
                    found_in is None or               \
                    (self.current_class != found_in and \
                        not self.is_subclass_of(self.current_class, found_in)):
                        self.error(
                            f"'{func_name}' is protected in '{found_in}' "
                            f"and cannot be called from '{self.current_class or 'global scope'}'", node
                        )

                elif visibility == "local":
                    if self.current_file != symbol.get("file"):
                        self.error(
                            f"'{func_name}' is local to its file "
                            f"and cannot be called from outside", node
                        )

                return symbol["type"]

        symbol = self.symbols.lookup_safe(func_name)
        if symbol is None:
            return "unknown"

        visibility = symbol.get("visibility", "public")
        if visibility == "local":
            if self.current_file != symbol.get("file"):
                self.error(
                    f"'{func_name}' is local to its file "
                    f"and cannot be called from outside", node
                )

        return symbol["type"]

    # -------------------------------------------------------
    # Statement checking
    # -------------------------------------------------------

    def check_stmt(self, node: Node):
        """
        Type-checks a single statement.
        Statements don't return values, they just have side effects!
        """

        if isinstance(node, VarDecl):
            self.check_var_decl(node)

        elif isinstance(node, ConstDecl):
            self.check_const_decl(node)

        elif isinstance(node, Assignment):
            self.check_assignment(node)

        elif isinstance(node, CompoundAssignment):
            self.check_compound_assignment(node)

        elif isinstance(node, ReturnStmt):
            self.check_return(node)

        elif isinstance(node, IfStmt):
            self.check_if(node)

        elif isinstance(node, WhileLoop):
            self.check_while(node)

        elif isinstance(node, DoWhileLoop):
            self.check_do_while(node)

        elif isinstance(node, ForLoop):
            self.check_for(node)

        elif isinstance(node, ForEachLoop):
            self.check_foreach(node)

        elif isinstance(node, MatchStmt):
            self.check_match(node)

        elif isinstance(node, (BreakStmt, ContinueStmt)):
            if self.loop_depth == 0:
                keyword = "break" if isinstance(node, BreakStmt) else "continue"
                self.error(f"'{keyword}' used outside of a loop", node)

        elif isinstance(node, FunctionCall):
            self.check_function_call(node)

        elif isinstance(node, (PostIncrement, PreIncrement)):
            self.check_increment(node)
        
        elif isinstance(node, IndexAccess):
            self.check_index_access(node)

        elif isinstance(node, TupleAccess):
            self.check_tuple_access(node)
        
        elif isinstance(node, TryRescue):
            self.check_try_rescue(node)

        elif isinstance(node, FailStmt):
            self.check_fail(node)

        elif isinstance(node, RethrowStmt):
            if self.rescue_depth == 0:
                self.error("'rethrow' used outside of a rescue block", node)
        else:
            # Expression used as statement
            self.check_expr(node)

    def check_var_decl(self, node: VarDecl):
        # 3D arrays not supported
        if node.type.count("[") > 2:
            dims = node.type.count("[")
            self.error(
                f"{dims}D arrays are not supported in Mocha. "
                f"Use a class or 2D array instead.",
                node
            )

        # Arrays of C-backed handle types are not supported: the array has no element
        # size for them (File[] currently dies at runtime with a bogus out-of-memory error)
        if node.type.endswith("[]") and node.type.split("[")[0] in ("File", "StringBuilder", "HashTable"):
            handle_type = node.type.split("[")[0]
            self.error(
                f"Arrays of {handle_type} are not supported. "
                f"Keep each {handle_type} in its own variable.",
                node
            )
            
        value_type = self.check_expr(node.value)

        # Empty array literal [] is compatible with any 1D array type; a 2D type needs
        # [[]] (one empty row) or alloc T[0][0], because [] is not built as a 2D array
        if value_type == "unknown[]" and node.type.endswith("[]"):
            if node.type.count("[") == 2:
                base_type = node.type.split("[")[0]
                self.error(
                    f"'{node.name}' is a 2D array ('{node.type}') and cannot be initialised "
                    f"with an empty '[]'. Write an empty 2D array as [[]] (one empty row) "
                    f"or alloc {base_type}[0][0].",
                    node
                )
        elif not self.types_compatible(node.type, value_type):
            self.error(
                f"Type mismatch in declaration of '{node.name}': "
                f"declared as '{node.type}' but value is '{value_type}'",
                node
            )

        # str cannot be null!
        if node.type == "str" and isinstance(node.value, NullLiteral):
            self.error(
                f"'{node.name}' is type 'str' which cannot be null. "
                f"Use empty string \"\" instead",
                node
            )

        self.symbols.declare(node.name, node.type)

        # Class instances and C-backed handle types are move-only, not aliasable — reject
        # `var p2: SomeClass = p;` where p is an existing variable
        move_only_builtins = ("File", "StringBuilder", "HashTable")
        if (node.type in self.class_nodes or node.type in move_only_builtins) and isinstance(node.value, Identifier):
            kind = "class instance" if node.type in self.class_nodes else f"{node.type} handle"
            self.error(
                f"Cannot alias {kind} '{node.value.name}' into '{node.name}': "
                f"{kind}s in Mocha are move-only, not copyable. "
                f"This prevents security issues and accidental mutations. "
                f"Construct a new one instead.",
                node
            )

    def check_const_decl(self, node: ConstDecl):
        """
        const MAX_SIZE: int = 100;
        SCREAMING_CASE already enforced by parser!
        """
        if node.type.count("[") > 2:
            dims = node.type.count("[")
            self.error(
                f"{dims}D arrays are not supported in Mocha. "
                f"Use a class or 2D array instead.",
                node
            )
            
        value_type = self.check_expr(node.value)
        
        # Empty array literal [] is compatible with any 1D array type; a 2D type needs
        # [[]] (one empty row) or alloc T[0][0], because [] is not built as a 2D array
        if value_type == "unknown[]" and node.type.endswith("[]"):
            if node.type.count("[") == 2:
                base_type = node.type.split("[")[0]
                self.error(
                    f"'{node.name}' is a 2D array ('{node.type}') and cannot be initialised "
                    f"with an empty '[]'. Write an empty 2D array as [[]] (one empty row) "
                    f"or alloc {base_type}[0][0].",
                    node
                )
            # else: trust the declared type (1D)
        elif not self.types_compatible(node.type, value_type):
            self.error(
                f"Type mismatch in constant '{node.name}': "
                f"declared as '{node.type}' but value is '{value_type}'",
                node
            )

        # Class instances and C-backed handle types are move-only, not aliasable — reject
        # `const P2: SomeClass = p;` where p is an existing variable
        move_only_builtins = ("File", "StringBuilder", "HashTable")
        if (node.type in self.class_nodes or node.type in move_only_builtins) and isinstance(node.value, Identifier):
            kind = "class instance" if node.type in self.class_nodes else f"{node.type} handle"
            self.error(
                f"Cannot alias {kind} '{node.value.name}' into '{node.name}': "
                f"{kind}s in Mocha are move-only, not copyable. "
                f"This prevents security issues and accidental mutations. "
                f"Construct a new one instead.",
                node
            )

        self.symbols.declare(node.name, node.type, is_const=True)
        
    # ---------------- #
    #      ARRAYS      #
    # ---------------- #

    def check_array_literal(self, node: ArrayLiteral) -> str:
        """
        [1, 2, 3] -> "int[]"
        All elements must be the same type!
        """
        if not node.elements:
            return "unknown[]"  # empty array, type unknown

        first_type = self.check_expr(node.elements[0])
        for i, elem in enumerate(node.elements[1:], 1):
            elem_type = self.check_expr(elem)
            if not self.types_compatible(first_type, elem_type):
                self.error(
                    f"Array element {i} has type '{elem_type}' but expected '{first_type}'. "
                    f"Arrays cannot mix types in Mocha",
                    node
                )
        return f"{first_type}[]"

    def check_index_access(self, node: IndexAccess) -> str:
        obj_type   = self.check_expr(node.obj)
        index_type = self.check_expr(node.index)

        # Dict access — only str key allowed!
        if obj_type == "dict":
            if index_type != "str":
                self.error(f"Dict key must be str, got '{index_type}'", node)
            return "any"

        if index_type != "int":
            self.error(f"Array index must be int, got '{index_type}'", node)

        elem_type = self.extract_element_type(obj_type)
        if elem_type is None:
            self.error(f"Cannot index into non-array type '{obj_type}'", node)
            return "unknown"
        return elem_type
    
    def check_index2d_access(self, node: Index2DAccess) -> str:
        obj_type = self.check_expr(node.obj)

        # Dict chained access masquerading as 2D access
        if obj_type == "dict":
            row_type = self.check_expr(node.row)
            col_type = self.check_expr(node.col)
            if row_type != "str":
                self.error(f"Dict key must be str, got '{row_type}'", node)
            if col_type != "str":
                self.error(f"Dict key must be str, got '{col_type}'", node)
            return "any"
        
        row_type = self.check_expr(node.row)
        col_type = self.check_expr(node.col)

        if row_type != "int":
            self.error(f"2D array row index must be int, got '{row_type}'", node)
        if col_type != "int":
            self.error(f"2D array col index must be int, got '{col_type}'", node)

        # Extract element type from 2D array type e.g. "int[3][3]" -> "int"
        elem_type = self.extract_element_type(obj_type)
        if elem_type is not None:
            elem_type = self.extract_element_type(elem_type)
        if elem_type is None:
            self.error(f"Cannot 2D-index into non-2D-array type '{obj_type}'", node)
            return "unknown"
        return elem_type

    def extract_element_type(self, array_type: str):
        """
        "int[]"    -> "int"
        "int[5]"   -> "int"
        "int[][]"  -> "int[]"
        "int[][3]" -> "int[]"
        "int"      -> None (not an array)
        """
        # Find the LAST [...] suffix and strip it
        if array_type.endswith("]"):
            bracket = array_type.rfind("[")
            if bracket != -1:
                return array_type[:bracket]
        return None
    
    # ---------------- #
    #      TUPLES      #
    # ---------------- #
    
    def check_tuple_literal(self, node: TupleLiteral) -> str:
        if not node.elements:
            self.error("Tuple cannot be empty.", node)
            return "unknown"
        types = [self.check_expr(elem) for elem in node.elements]
        if len(set(types)) > 1:
            self.error(
                f"Mocha tuples are homogeneous — all elements must be the same type. "
                f"Got: {', '.join(types)}. For mixed types, use a dict.", node
            )
            return "unknown"
        return f"({types[0]}, {len(types)})"

    def check_tuple_access(self, node: TupleAccess) -> str:
        tuple_type = self.check_expr(node.obj)
        if not tuple_type.startswith("("):
            self.error(f"'#' access used on non-tuple type '{tuple_type}'", node)
            return "unknown"
        inner = tuple_type[1:-1]  # strip parens
        parts = [p.strip() for p in inner.rsplit(",", 1)]
        elem_type = parts[0]
        count = int(parts[1]) if len(parts) == 2 and parts[1].isdigit() else None
        if count is not None and node.index >= count:
            self.error(
                f"Tuple index {node.index} out of range. "
                f"Tuple has {count} elements (0 to {count - 1}).", node
            )
            return "unknown"
        return elem_type
    
    # ---------------- #
    #        SET       #
    # ---------------- #
    
    def check_set_literal(self, node: SetLiteral) -> str:
        if not node.elements:
            return "set<unknown>"
        
        first_type = self.check_expr(node.elements[0])
        for elem in node.elements[1:]:
            elem_type = self.check_expr(elem)
            if not self.types_compatible(first_type, elem_type):
                self.error(
                    f"Set elements must all be the same type (first element is '{first_type}'), "
                    f"but got '{elem_type}'", node
                )
        
        # Non-primitive types are treated as object
        if first_type not in ("int", "float", "str", "bool"):
            return "set<object>"
        
        return f"set<{first_type}>"

    def check_assignment(self, node: Assignment):
        """
        x = 5;  or  this.name = "Shiv";
        Checks:
        - target exists
        - target is not a constant
        - value type matches target type
        """
        if isinstance(node.target, TupleAccess):
            self.error("Cannot assign to tuple element. Tuples are immutable in Mocha.", node)
            return
        
        # Complex is immutable: c.real = 9 would be silently ignored by codegen
        if isinstance(node.target, MemberAccess):
            target_obj_type = self.check_expr(node.target.obj)
            if target_obj_type == "Complex":
                self.error(
                    f"Cannot assign to '{node.target.member}': Complex is immutable in Mocha. "
                    f"Create a new one instead, e.g. c = Complex(9, c.imag)",
                    node
                )
                return
        
        value_type = self.check_expr(node.value)
        # C-backed handle types have no RC: storing a variable of one into a field or an
        # array/dict slot would leave two owners of one object
        if not isinstance(node.target, Identifier) and isinstance(node.value, Identifier) \
                and value_type in ("File", "StringBuilder", "HashTable"):
            self.error(
                f"Cannot store {value_type} handle '{node.value.name}' into a field or element: "
                f"{value_type} handles in Mocha are move-only, not copyable. "
                f"Construct a new one in place instead.",
                node
            )
        # Get target name and check it's not const
        if isinstance(node.target, Identifier):
            symbol = self.symbols.lookup_safe(node.target.name)
            if symbol:
                if symbol["is_const"]:
                    self.error(
                        f"Cannot reassign constant '{node.target.name}'. "
                        f"Constants are immutable in Mocha", node
                    )
                if not self.types_compatible(symbol["type"], value_type):
                    self.error(
                        f"Type mismatch: cannot assign '{value_type}' "
                        f"to '{node.target.name}' which is '{symbol['type']}'", node
                    )
                # Class instances and C-backed handle types are move-only: `g = f;`
                # would leave two variables owning one object. Self-assignment (`c = c;`)
                # creates no second owner, so it is allowed.
                move_only_builtins = ("File", "StringBuilder", "HashTable")
                if (symbol["type"] in self.class_nodes or symbol["type"] in move_only_builtins) \
                        and isinstance(node.value, Identifier) \
                        and node.value.name != node.target.name:
                    kind = "class instance" if symbol["type"] in self.class_nodes else f"{symbol['type']} handle"
                    self.error(
                        f"Cannot alias {kind} '{node.value.name}' into '{node.target.name}': "
                        f"{kind}s in Mocha are move-only, not copyable. "
                        f"This prevents security issues and accidental mutations. "
                        f"Construct a new one instead.",
                        node
                    )

        elif isinstance(node.target, MemberAccess):
            # this.field = value - basic check
            field_type = self.check_expr(node.target)
            # null is not a number: it can't clear an int/vast/float/bool field
            if type(node.value).__name__ == "NullLiteral" and field_type in ("int", "vast", "float", "bool"):
                self.error(
                    f"Cannot assign null to '{node.target.member}' which is '{field_type}'. "
                    f"null is only valid for str, class, array and other pointer types; "
                    f"use 0 to reset a number.",
                    node
                )
            # primitive field: the value's primitive type must be compatible (same rule as variables)
            elif field_type in ("int", "vast", "float", "bool", "str") \
                    and value_type in ("int", "vast", "float", "bool", "str") \
                    and not self.types_compatible(field_type, value_type):
                self.error(
                    f"Type mismatch: cannot assign '{value_type}' "
                    f"to field '{node.target.member}' which is '{field_type}'",
                    node
                )

        elif isinstance(node.target, IndexAccess):
            # Const check
            if isinstance(node.target.obj, Identifier):
                symbol = self.symbols.lookup_safe(node.target.obj.name)
                if symbol and symbol["is_const"]:
                    self.error(
                        f"Cannot mutate constant '{node.target.obj.name}'. "
                        f"Constants are immutable in Mocha", node
                    )
            obj_type = self.check_expr(node.target.obj)
            self.check_expr(node.target.index)

            # Dict assignment — always valid, values are dynamic
            if obj_type == "dict":
                self.check_expr(node.target.index)  # just check key is valid expr
                if isinstance(node.target.obj, Identifier) and isinstance(node.value, Identifier) \
                        and node.target.obj.name == node.value.name:
                    self.error(
                        f"Cannot store dict '{node.value.name}' inside itself. "
                        f"That creates a cycle, and printing or releasing it would never end", node
                    )
                return

            elem_type = self.extract_element_type(obj_type)
            if elem_type is None:
                self.error(f"Cannot index into non-array type '{obj_type}'", node)
            elif not self.types_compatible(elem_type, value_type):
                self.error(
                    f"Cannot assign '{value_type}' to array of '{elem_type}'", node
                )
        
        elif isinstance(node.target, Index2DAccess):
            # Const check
            if isinstance(node.target.obj, Identifier):
                symbol = self.symbols.lookup_safe(node.target.obj.name)
                if symbol and symbol["is_const"]:
                    self.error(
                        f"Cannot mutate constant '{node.target.obj.name}'. "
                        f"Constants are immutable in Mocha", node
                    )
            obj_type  = self.check_expr(node.target.obj)
            # Nested dict write, e.g. d["a"]["b"] = v -- values are dynamic, always valid
            if obj_type == "dict":
                return
            elem_type = self.extract_element_type(obj_type)
            if elem_type is not None:
                elem_type = self.extract_element_type(elem_type)
            if elem_type is None:
                self.error(f"Cannot index into non-2D-array type '{obj_type}'", node)
            elif not self.types_compatible(elem_type, value_type):
                self.error(
                    f"Cannot assign '{value_type}' to 2D array of '{elem_type}'", node
                )

    # ---------------- #
    #    DICTIONARY    #
    # ---------------- #

    def check_dict_literal(self, node: DictLiteral) -> str:
        for key, value in node.pairs:
            key_type = self.check_expr(key)
            if key_type != "str":
                self.error(f"Dict keys must be str, got '{key_type}'", node)
            self.check_expr(value)
        return "dict"
    
    
    def check_compound_assignment(self, node: CompoundAssignment):
        """
        x += 5;  x -= 3;  etc.
        Target must be numeric and not const.
        """
        target_type = self.check_expr(node.target)
        value_type  = self.check_expr(node.value)

        # Complex is immutable: c.real += 5 must not reach codegen
        if isinstance(node.target, MemberAccess):
            target_obj_type = self.check_expr(node.target.obj)
            if target_obj_type == "Complex":
                self.error(
                    f"Cannot use '{node.op}' on '{node.target.member}': Complex is immutable in Mocha. "
                    f"Create a new one instead, e.g. c = Complex(c.real + 5, c.imag)",
                    node
                )
                return

        if isinstance(node.target, Identifier):
            symbol = self.symbols.lookup_safe(node.target.name)
            if symbol and symbol["is_const"]:
                self.error(
                    f"Cannot use '{node.op}' on constant '{node.target.name}'", node
                )

        elif isinstance(node.target, IndexAccess):
            if isinstance(node.target.obj, Identifier):
                symbol = self.symbols.lookup_safe(node.target.obj.name)
                if symbol and symbol["is_const"]:
                    self.error(
                        f"Cannot mutate constant '{node.target.obj.name}'. "
                        f"Constants are immutable in Mocha", node
                    )

        elif isinstance(node.target, Index2DAccess):
            if isinstance(node.target.obj, Identifier):
                symbol = self.symbols.lookup_safe(node.target.obj.name)
                if symbol and symbol["is_const"]:
                    self.error(
                        f"Cannot mutate constant '{node.target.obj.name}'. "
                        f"Constants are immutable in Mocha", node
                    )

        if target_type not in self.NUMERIC_TYPES:
            self.error(
                f"'{node.op}' requires a numeric type, got '{target_type}'", node
            )
        if value_type not in self.NUMERIC_TYPES:
            self.error(
                f"'{node.op}' requires a numeric value, got '{value_type}'", node
            )

    def check_return(self, node: ReturnStmt):
        """
        return a + b;
        Checks return type matches the function's declared return type!
        """
        if self.current_return is None:
            self.error("'return' used outside of a function", node)
            return

        if node.value is None:
            if self.current_return != "null":
                self.error(
                    f"Empty return in function that should return "
                    f"'{self.current_return}'", node
                )
            return

        value_type = self.check_expr(node.value)
        if not self.types_compatible(self.current_return, value_type):
            self.error(
                f"Return type mismatch: function declared to return "
                f"'{self.current_return}' but returning '{value_type}'", node
            )

    def check_stmt_list(self, statements: list):
        """ Type-check statements in order (no scope change) and flag code that can never run """
        left_block = False      # an earlier statement always leaves this block
        reported = False        # report unreachable code once per block
        for stmt in statements:
            if left_block and not reported:
                self.error("Unreachable code: this statement can never run, because an earlier statement always leaves the block.", stmt)
                reported = True
            self.check_stmt(stmt)
            if not left_block and (self.has_return([stmt]) or isinstance(stmt, (BreakStmt, ContinueStmt))):
                left_block = True

    def check_block(self, statements: list):
        """ Type-check a list of statements in a new scope """
        self.symbols.push_scope()
        self.check_stmt_list(statements)
        self.symbols.pop_scope()

    def check_if(self, node: IfStmt):
        condition_type = self.check_expr(node.condition)
        if condition_type not in ("bool", "unknown"):
            self.error(
                f"If condition must be bool, got '{condition_type}'. "
                f"Mocha does not allow truthy/falsy coercion", node
            )
        self.check_block(node.then_body)

        for elif_condition, elif_body in node.else_ifs:
            c_type = self.check_expr(elif_condition)
            if c_type not in ("bool", "unknown"):
                self.error(
                    f"else if condition must be bool, got '{c_type}'", node
                )
            self.check_block(elif_body)

        if node.else_body:
            self.check_block(node.else_body)

    def can_leave_loop(self, node) -> bool:
        """True if anything inside `node` could end the enclosing loop:
        break, return, fail, or a call to exit. Deliberately conservative:
        a break in a nested loop also counts, so we never reject a valid loop."""
        if isinstance(node, (BreakStmt, ReturnStmt, FailStmt)):
            return True
        if isinstance(node, FunctionCall):
            fname = node.name.name if isinstance(node.name, Identifier) else None
            if fname in ("c_exit", "exit"):
                return True
        if isinstance(node, (list, tuple)):
            return any(self.can_leave_loop(x) for x in node)
        fields = getattr(node, "__dataclass_fields__", None)
        if fields:
            return any(self.can_leave_loop(getattr(node, f, None)) for f in fields)
        return False

    def check_infinite_loop(self, node, kind: str):
        if self.is_literal_true(node.condition) and not self.can_leave_loop(node.body):
            self.error(
                f"Infinite loop: '{kind} (true)' has no break, return, fail or exit "
                f"inside it, so it can never end", node
            )

    def check_while(self, node: WhileLoop):
        self.loop_depth += 1
        try:
            condition_type = self.check_expr(node.condition)
            if condition_type != "bool":
                self.error(f"While condition must be bool, got '{condition_type}'", node)
            self.check_block(node.body)
            self.check_infinite_loop(node, "while")
        finally:
            self.loop_depth -= 1

    def check_do_while(self, node: DoWhileLoop):
        self.loop_depth += 1
        try:
            self.check_block(node.body)
            condition_type = self.check_expr(node.condition)
            if condition_type != "bool":
                self.error(f"Do-while condition must be bool, got '{condition_type}'", node)
            self.check_infinite_loop(node, "do-while")
        finally:
            self.loop_depth -= 1

    def check_for(self, node: ForLoop):
        self.loop_depth += 1
        self.symbols.push_scope()
        try:
            self.check_stmt(node.init)
            condition_type = self.check_expr(node.condition)
            if condition_type != "bool":
                self.error(f"For loop condition must be bool, got '{condition_type}'", node)
            self.check_expr(node.step)
            self.check_stmt_list(node.body)
            self.check_infinite_loop(node, "for")
        finally:
            self.symbols.pop_scope()
            self.loop_depth -= 1

    def check_foreach(self, node: ForEachLoop):
        self.loop_depth += 1

        # Set iteration
        if isinstance(node.iterable, SetIterable):
            set_type = self.check_expr(node.iterable.set_expr)
            if not set_type.startswith("set<"):
                self.error(f"Expected a set in 'for each ... in <...>', got '{set_type}'", node)
            # Extract element type from set<int> -> int
            elem_type = set_type[4:-1]
            node.var_type = elem_type
            self.symbols.push_scope()
            try:
                self.symbols.declare(node.var_name, elem_type)
                self.check_stmt_list(node.body)
            finally:
                self.symbols.pop_scope()
                self.loop_depth -= 1
            return

        iterable_type = self.check_expr(node.iterable)
        if iterable_type and iterable_type.endswith("[]"):
            elem_type = iterable_type[:-2]
        else:
            if iterable_type not in ("unknown", "dict"):
                self.error(
                    f"'for each' requires an array or set, got '{iterable_type}'. "
                    f"Use 'for each x in arr' for arrays or 'for each x in <s>' for sets.", node
                )
            elem_type = "unknown"

        var_type = node.var_type if node.var_type else elem_type
        node.var_type = var_type
        self.symbols.push_scope()
        try:
            self.symbols.declare(node.var_name, var_type)
            self.check_stmt_list(node.body)
        finally:
            self.symbols.pop_scope()
            self.loop_depth -= 1

    def check_match(self, node: MatchStmt):
        val_type    = self.check_expr(node.value)
        has_default = False
        for case in node.cases:
            if case.is_default:
                has_default = True
            if case.pattern:
                if isinstance(case.pattern, Identifier) and case.condition:
                    self.symbols.push_scope()
                    self.symbols.declare(case.pattern.name, val_type)
                    cond_type = self.check_expr(case.condition)
                    if cond_type != "bool":
                        self.error(f"'when' condition must be bool, got '{cond_type}'", node)
                    self.check_block(case.body)
                    self.symbols.pop_scope()
                    continue
                self.check_expr(case.pattern)
            if case.condition:
                cond_type = self.check_expr(case.condition)
                if cond_type != "bool":
                    self.error(f"'when' condition must be bool, got '{cond_type}'", node)
            self.check_block(case.body)
        if not has_default:
            self.error("Match statement must have a 'default' case.", node)

    # -------------------------------------------------------
    # Function and class checking
    # -------------------------------------------------------

    def is_literal_true(self, node):
        # True only for the literal `true` (so `while true`, not `while x`)
        return isinstance(node, BoolLiteral) and node.value is True
    
    def has_loop_break(self, stmts):
        # True if a `break` in these statements could leave the CURRENT loop.
        # Nested loops are skipped: their breaks only leave themselves.
        for stmt in stmts:
            if isinstance(stmt, BreakStmt):
                return True
            if isinstance(stmt, IfStmt):
                if self.has_loop_break(stmt.then_body):
                    return True
                for _cond, body in stmt.else_ifs:
                    if self.has_loop_break(body):
                        return True
                if stmt.else_body and self.has_loop_break(stmt.else_body):
                    return True
            if isinstance(stmt, MatchStmt):
                for c in stmt.cases:
                    if self.has_loop_break(c.body):
                        return True
        return False
    
    def has_return(self, stmts):
        for stmt in stmts:
            if isinstance(stmt, ReturnStmt):
                return True
            if isinstance(stmt, IfStmt):
                # every path must return: then, each else-if, and a final else
                if (self.has_return(stmt.then_body) and
                    all(self.has_return(body) for _cond, body in stmt.else_ifs) and
                    stmt.else_body and
                    self.has_return(stmt.else_body)):
                    return True
            if isinstance(stmt, (WhileLoop, DoWhileLoop, ForLoop)):
                # a loop on literal `true` with no break that can leave it never completes
                if self.is_literal_true(stmt.condition) and not self.has_loop_break(stmt.body):
                    return True
            if isinstance(stmt, MatchStmt):
                # needs a default, and every case must really return (a break is not a return)
                has_default = any(c.is_default for c in stmt.cases)
                if has_default and all(self.has_return(c.body) for c in stmt.cases):
                    return True
        return False
    
    def check_function(self, node):
        _ex = self.symbols.lookup_safe(node.name)
        if not _ex or str(_ex.get("file") or "").startswith("mchi:"):
            visibility = "local" if getattr(node, 'is_local', False) else "public"
            self.symbols.declare(
                node.name, node.return_type, is_function=True,
                visibility=visibility, file=self.current_file
            )

        prev_return = self.current_return
        self.current_return = node.return_type

        # Track if we're in a shared method
        prev_shared = getattr(self, 'current_shared', False)
        self.current_shared = getattr(node, 'is_shared', False)

        self.symbols.push_scope()
        for param in node.params:
            self.symbols.declare(param.name, param.type)
        self.check_stmt_list(node.body)
        self.symbols.pop_scope()

        self.current_return = prev_return
        self.current_shared = prev_shared

        if node.return_type != "null":
            if getattr(node, 'is_native', False):
                return #native functions have no body
            if not self.has_return(node.body):
                self.error(
                    f"Function '{node.name}' "
                    f"declared as '{node.return_type}' "
                    f"but has no return statement. "
                    f"Clang will throw fatal error without it.", node
                )
    
    def check_extend(self, node: ExtendDecl):
        prev_class = self.current_class
        self.current_class = node.type_name
        prev_file = self.current_file
        self.current_file = getattr(node, 'source_file', None)

        for func in node.body:
            # Register 'this' as the extended type
            self.symbols.push_scope()
            self.symbols.declare("this", node.type_name)
            self.check_function(func)
            self.symbols.pop_scope()

        self.current_class = prev_class
        self.current_file = prev_file
    
    def is_subclass_of(self, cls: str, parent: str) -> bool:
        """True if cls descends from parent through any of its parents"""
        all_parents = getattr(self, 'all_parents', {})

        def parents_of(name):
            if name in all_parents:
                return all_parents[name]
            single = self.inheritance.get(name)
            return [single] if single else []

        seen = set()
        stack = list(parents_of(cls))
        while stack:
            current = stack.pop()
            if current == parent:
                return True
            if current in seen:
                continue
            seen.add(current)
            stack.extend(parents_of(current))
        return False

    def check_class(self, node: ClassDecl):
        """
        Checks a class declaration.
        Declares all fields and methods, then checks method bodies.
        """
        self.check_diamond_problem(node)
        if not self.symbols.lookup_safe(node.name):
            self.symbols.declare(node.name, node.name, is_class=True)

        # Track inheritance
        if node.parents:
            self.inheritance[node.name] = node.parents[0]
            if not hasattr(self, 'all_parents'):
                self.all_parents = {}
            self.all_parents[node.name] = list(node.parents)

        prev_class = self.current_class
        self.current_class = node.name

        self.symbols.push_scope()

        # First pass: declare all fields and methods
        # (so methods can reference each other!)
        for member in node.body:
            if isinstance(member, FieldDecl):
                if getattr(member, 'is_weak', False):
                    if "[" in member.type or not (member.type in self.class_nodes or self.symbols.lookup_safe(member.type)):
                        self.error(f"'weak' only applies to a field whose type is a single class, not '{member.type}'", member)
                if getattr(member, 'is_shared', False):
                    self.error("'shared' is not allowed on fields — use a module-level variable instead", member)
                self.symbols.declare(
                    member.name, member.type,
                    visibility=member.visibility
                )
                self.symbols.scopes[0][f"{node.name}.{member.name}"] = {
                    "type": member.type, "is_const": False,
                    "is_function": False, "is_class": False,
                    "visibility": member.visibility,
                }
            elif isinstance(member, MethodDecl):
                self.symbols.declare(
                    member.name, member.return_type,
                    is_function=True,
                    visibility=member.visibility
                )
                self.symbols.scopes[0][f"{node.name}.{member.name}"] = {
                    "type": member.return_type, "is_const": False,
                    "is_function": True, "is_class": False,
                    "visibility": member.visibility,
                }

        # Second pass: check method bodies
        for member in node.body:
            if isinstance(member, MethodDecl):
                self.check_function(member)
            elif isinstance(member, FieldDecl) and member.value:
                self.check_expr(member.value)

        self.symbols.pop_scope()
        self.current_class = prev_class

        # Interface conformance: every required method must exist with matching signature
        for interface_name in node.interfaces:  # the AST field is named interfaces
            if interface_name not in self.interface_methods:
                self.error(
                    f"Unknown interface '{interface_name}'", node
                )
                continue

            required = self.interface_methods[interface_name]

            # Collect class's actual methods
            class_methods = {}
            for member in node.body:
                 if isinstance(member, (FunctionDecl, MethodDecl)):
                    class_methods[member.name] = {
                        "return_type": member.return_type,
                        "params": [(p.name, p.type) for p in member.params]
                    }
                    
            for method_name, sig in required.items():
                if method_name not in class_methods:
                    param_str = ", ".join(
                        f"{n}: {t}" for n, t in sig["params"]
                    )
                    self.error(
                        f"Class '{node.name}' implements "
                        f"'{interface_name}' but missing "
                        f"'{method_name}({param_str}) -> {sig['return_type']}'\n"
                        f"Hint: Add to '{node.name}':\n"
                        f"    function {method_name}({param_str}) "
                        f"-> {sig['return_type']} {{ ... }};", node
                    )
                else:
                    actual = class_methods[method_name]
                    # Check return type
                    if actual["return_type"] != sig["return_type"]:
                        self.error(
                            f"'{node.name}.{method_name}' "
                            f"return type '{actual['return_type']}' doesn't "
                            f"match interface '{sig['return_type']}'", node
                        )
                    # Check param types
                    if len(actual["params"]) != len(sig["params"]):
                        self.error(
                            f"'{node.name}.{method_name}' "
                            f"wrong number of parameters for "
                            f"interface '{interface_name}'", node
                        )
                    else:
                        for (an, at), (_, it) in zip(
                            actual["params"], sig["params"]
                        ):
                            if at != it:
                                self.error(
                                    f"'{node.name}.{method_name}' "
                                    f"parameter '{an}: {at}' doesn't "
                                    f"match interface type '{it}'", node
                                )
    
    def get_all_methods(self, class_name: str) -> set:
        """Recursively collect all method names from a class and its ancestors."""
        node = self.get_class_node(class_name)
        if not node:
            return set()
        methods = set()
        # Own methods
        for member in node.body:
            if isinstance(member, MethodDecl):
                methods.add(member.name)
        # Inherited methods
        for parent_name in getattr(node, 'parents', []):
            methods |= self.get_all_methods(parent_name)
        return methods
    
    def get_all_fields(self, class_name: str) -> set:
        node = self.get_class_node(class_name)
        if not node:
            return set()
        fields = set()
        for member in node.body:
            if isinstance(member, FieldDecl):
                fields.add(member.name)
        for parent_name in getattr(node, 'parents', []):
            fields |= self.get_all_fields(parent_name)
        return fields

    def check_diamond_problem(self, node: ClassDecl):
        if not hasattr(node, 'parents') or len(node.parents) < 2:
            return

        parent_methods = {}  # method_name -> [parent_names]

        for parent_name in node.parents:
            for method_name in self.get_all_methods(parent_name):
                if method_name not in parent_methods:
                    parent_methods[method_name] = []
                parent_methods[method_name].append(parent_name)

        for method_name, parents in parent_methods.items():
            if len(parents) > 1:
                key = f"{node.name}.{method_name}"
                self.diamond_conflicts[key] = parents

        # Field diamond check
        parent_fields = {}
        for parent_name in node.parents:
            for field_name in self.get_all_fields(parent_name):
                if field_name not in parent_fields:
                    parent_fields[field_name] = []
                parent_fields[field_name].append(parent_name)

        for field_name, parents in parent_fields.items():
            if len(parents) > 1:
                self.error(
                    f"Diamond conflict: field '{field_name}' is inherited from "
                    f"both {' and '.join(parents)} in class '{node.name}'. "
                    f"Mocha does not support diamond inheritance of fields — "
                    f"rename one of the conflicting fields to resolve this.", node
                )
                
    def check_interface(self, node: InterfaceDecl):
        # Store method signatures for later enforcement
        methods = {}
        for method in node.methods:
            methods[method.name] = {
                "return_type": method.return_type,
                "params": [(p.name, p.type) for p in method.params]
            }
        self.interface_methods[node.name] = methods
        self.symbols.declare(node.name, node.name, is_class=True)

    def get_class_node(self, name: str):
        return self.class_nodes.get(name, None)
    
    def check_try_rescue(self, node: TryRescue):
        # try body in its own scope
        self.try_depth += 1
        self.symbols.push_scope()
        self.check_stmt_list(node.try_body)
        self.symbols.pop_scope()
        self.try_depth -= 1

        # rescue body in its own scope
        self.rescue_depth += 1
        self.symbols.push_scope()
        if node.binding:
            self.symbols.declare(node.binding, "str")
        self.check_stmt_list(node.rescue_body)
        self.symbols.pop_scope()
        self.rescue_depth -= 1

    def check_fail(self, node: FailStmt):
        msg_type = self.check_expr(node.message)
        if msg_type != "str":
            self.error(
                f"'fail' expects a str message, got '{msg_type}'",
                node
            )

    # -------------------------------------------------------
    # STEP 8: Top-level check - the entry point!
    # -------------------------------------------------------

    def check(self, program: Program) -> list:
        """
        Entry point. Checks the entire program.
        Returns list of errors (empty = all good!)
        """

        # PRE-PASS: register all top-level function signatures first
        # so functions can call each other regardless of order!
        for node in program.statements:
            if isinstance(node, FunctionDecl):
                existing = self.symbols.lookup_safe(node.name)
                if existing and not str(existing.get("file") or "").startswith("mchi:"):
                    existing_node = next(
                        n for n in program.statements
                        if isinstance(n, FunctionDecl) and n.name == node.name
                    )
                    def fmt(n):
                        params = ", ".join(
                            f"{p.name}: {p.type}" for p in n.params
                            if p.name != "didLoad"
                        )
                        return f"function {n.name}({params}) -> {n.return_type}"

                    self.compile_error(
                        f"Illegal redefinition of "
                        f"function {node.name} in scope. Its versions are:\n"
                        f"  {fmt(existing_node)} {{...}};\n"
                        f"  and {fmt(node)} {{...}};\n"
                        f"Please resolve this ambiguity by renaming one of the functions. "
                        f"Mocha prohibits Function OverLoading",
                        node=node
                    )
                else:
                    visibility = "local" if getattr(node, 'is_local', False) else "public"
                    self.symbols.declare(
                        node.name, node.return_type, is_function=True,
                        visibility=visibility, file=getattr(node, 'source_file', None)
                    )
                    self.function_nodes[node.name] = node
            elif isinstance(node, ClassDecl):
                self.class_nodes[node.name] = node
                if not self.symbols.lookup_safe(node.name):
                    self.symbols.declare(node.name, node.name, is_class=True)
                for member in node.body:
                    if isinstance(member, FieldDecl):
                        key = f"{node.name}.{member.name}"
                        if not self.symbols.lookup_safe(key):
                            self.symbols.declare(key, member.type, visibility=member.visibility)
            elif isinstance(node, ExtendDecl):
                # Register extension methods as "type_name.method_name"
                for func in node.body:
                    key = f"{node.type_name}.{func.name}"
                    visibility = "local" if getattr(func, 'is_local', False) else "public"
                    self.symbols.declare(
                        key, func.return_type, is_function=True,
                        visibility=visibility, file=getattr(node, 'source_file', None)
                    )
            elif isinstance(node, TagDecl):
                self.tag_types.add(node.name)
                # Register tag type itself
                if not self.symbols.lookup_safe(node.name):
                    self.symbols.declare(node.name, node.name, is_class=True)
                # Register each member as a constant of the tag's type
                for member in node.members:
                    key = f"{node.name}.{member}"
                    if not self.symbols.lookup_safe(key):
                        self.symbols.declare(key, node.name, is_const=True)


        for node in program.statements:
            if isinstance(node, ImportStmt):
                name = node.alias if node.alias else node.module
                if name:  # skip empty-named from-imports
                    self.symbols.declare(name, "module")

            elif isinstance(node, ClassDecl):
                self.check_class(node)

            elif isinstance(node, InterfaceDecl):
                self.check_interface(node)
            
            elif isinstance(node, TagDecl):
                pass  # already handled in pre-pass

            elif isinstance(node, FunctionDecl):
                self.current_file = getattr(node, 'source_file', None)
                self.check_function(node)

            elif isinstance(node, MethodDecl):
                self.check_function(node)

            elif isinstance(node, ExtendDecl):
                self.check_extend(node)

            else:
                try:
                    self.check_stmt(node)
                except MochaTypeError as e:
                    self.errors.append(e)
        
        # Collect all didLoad entry points
        entry_points = []
        for node in program.statements:
            if isinstance(node, FunctionDecl) and node.has_didLoad:
                entry_points.append(node.name)
            elif isinstance(node, ClassDecl):
                for member in node.body:
                    if isinstance(member, MethodDecl) and member.has_didLoad:
                        entry_points.append(f"{node.name}.{member.name}")

        if len(entry_points) == 0:
            self.compile_error(
                "No entry point found. Mark one function with 'didLoad' as its first parameter. "
                "Example: function main(didLoad, name: str) -> null { ... };"
            )
        elif len(entry_points) > 1:
            self.compile_error(
                f"Multiple entry points found: {', '.join(entry_points)}. "
                f"Only one function can have 'didLoad'."
            )

        return self.errors

if __name__ == "__main__":
    from mocha_lexer import Lexer
    from mocha_parser import Parser