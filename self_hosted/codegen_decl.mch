// mocha-lib-deps: mocha-string
// ============================================================
// codegen_decl.mch — Function, class, extend, tag declarations
// ============================================================

extend CodeGen {

    // --------------------------------------------------------
    // Helper: check if last emitted line is a terminator
    // --------------------------------------------------------

    function lastIsTerminator() -> bool {
        if (this.output.length == 0) { return false; };
        var last: str = this.output[this.output.length - 1];
        if (last.contains("ret "))       { return true; };
        if (last.contains("br "))        { return true; };
        if (last.contains("unreachable")) { return true; };
        return false;
    };

    function emitBlank() -> null {
        this.emit("");
    };

    // --------------------------------------------------------
    // Two-pass function emission helper
    // saves/restores output buffer so allocas go first
    // --------------------------------------------------------

    function beginFunctionBody() -> int {
        this.entry_allocas = [];
        return this.output.length;
    };

    function endFunctionBody(from_idx: int, ret_llvm: str, func_name: str, param_str: str) -> null {
        if (this.lastIsTerminator() == false) {
            if (this.push_name != "") { this.emit("  call void @mocha_stack_pop()"); };
            if (ret_llvm == "void") {
                this.emit("  ret void");
            } else if (ret_llvm == "double") {
                this.emit("  ret double 0.0");
            } else if (ret_llvm.charAt(ret_llvm.length - 1) == "*") {
                this.emit("  ret " + ret_llvm + " null");
            } else {
                this.emit("  ret " + ret_llvm + " 0");
            };
        };

        // body lines are everything emitted since start; rebuild output around them
        var rebuilt: str[] = [];
        var k: int = 0;
        while (k < from_idx) {
            rebuilt.push(this.output[k]);
            k += 1;
        };
        rebuilt.push("define " + ret_llvm + " @" + func_name + "(" + param_str + ") {");
        rebuilt.push("entry:");
        var ai: int = 0;
        while (ai < this.entry_allocas.length) {
            rebuilt.push(this.entry_allocas[ai]);
            ai += 1;
        };
        if (this.push_name != "") { rebuilt.push(this.stackPushLine(this.push_name, this.push_line)); };
        var bi: int = from_idx;
        while (bi < this.output.length) {
            rebuilt.push(this.output[bi]);
            bi += 1;
        };
        rebuilt.push("}");
        rebuilt.push("");
        this.output = rebuilt;
    };

    // --------------------------------------------------------
    // genFunction
    // --------------------------------------------------------

    function genFunction(node: ASTNode) -> null {
        // Native function — register and emit declare only
        if (node.flag2) {
            var ret_llvm: str = this.toLLVMType(node.type_str);
            var param_str: str = "";
            var pi: int = 0;
            while (pi < node.params.length) {
                var p: ASTNode = node.params[pi];
                if (p.value == "didLoad") { pi = pi + 1; continue; };
                if (pi > 0 && param_str != "") { param_str = param_str + ", "; };
                param_str = param_str + this.toLLVMParamType(p.type_str);
                pi = pi + 1;
            };
            var decl: str = "declare " + ret_llvm + " @" + node.extra + "(" + param_str + ")";
            var already: bool = false;
            var di: int = 0;
            while (di < this.extra_declares.length) {
                if (this.extra_declares[di] == decl) { already = true; };
                di = di + 1;
            };
            if (already == false) {
                this.extra_declares.push(decl);
            };
            // register mocha name -> c name
            this.putLF(node.value, node.extra + "|" + ret_llvm);
            this.putMRT(node.value, ret_llvm);
            this.putMRT(node.extra, ret_llvm);
            return;
        };

        var ret_llvm: str = this.toLLVMType(node.type_str);

        // Build param string
        var param_str: str = "";
        if (this.current_class != "" && node.flag1 == false) {
            // instance method — prepend this
            param_str = "%struct." + this.current_class + "* %this";
        };
        var pi2: int = 0;
        while (pi2 < node.params.length) {
            var p2: ASTNode = node.params[pi2];
            if (p2.value == "didLoad") { pi2 = pi2 + 1; continue; };
            if (param_str != "") { param_str = param_str + ", "; };
            param_str = param_str + this.toLLVMParamType(p2.type_str) + " %" + p2.value;
            pi2 = pi2 + 1;
        };

        this.putMRT(node.value, ret_llvm);

        var prev_return:  str  = this.current_return_type;
        var prev_in_func: bool = this.in_function;
        this.current_return_type = ret_llvm;
        this.in_function         = true;

        // Save locals
        this.local_ptrs        = HashTable();
        this.local_types       = HashTable();
        this.local_mocha_types = HashTable();
        this.local_name_counts = HashTable();

        var saved: int = this.beginFunctionBody();

        // Store this
        if (this.current_class != "" && node.flag1 == false) {
            var this_type: str = "%struct." + this.current_class + "*";
            var this_ptr:  str = "%this.ptr";
            this.entry_allocas.push("  " + this_ptr + " = alloca " + this_type);
            this.emit("  store " + this_type + " %this, " + this_type + "* " + this_ptr);
            this.local_ptrs.put("this", this_ptr); this.keep.push(this_ptr);
            this.local_types.put("this", this_type); this.keep.push(this_type);
            this.local_mocha_types.put("this", this.current_class);
        };

        // Store params
        var pi3: int = 0;
        while (pi3 < node.params.length) {
            var p3: ASTNode = node.params[pi3];
            if (p3.value == "didLoad") { pi3 = pi3 + 1; continue; };
            var pt:  str = this.toLLVMParamType(p3.type_str);
            var ptr: str = "%" + p3.value + ".ptr";
            this.entry_allocas.push("  " + ptr + " = alloca " + pt);
            this.emit("  store " + pt + " %" + p3.value + ", " + pt + "* " + ptr);
            this.local_ptrs.put(p3.value, ptr); this.keep.push(ptr);
            this.local_types.put(p3.value, pt); this.keep.push(pt);
            this.local_mocha_types.put(p3.value, p3.type_str);
            pi3 = pi3 + 1;
        };

        // zero every field before the constructor body runs
        if (this.current_class != "") {
            if (node.value == this.current_class + "_constructor") {
                this.emitFieldZeroInits(this.current_class, "%this");
            };
        };
        // Body
        var bi: int = 0;
        while (bi < node.body.length) {
            this.genStmt(node.body[bi]);
            bi = bi + 1;
        };

        this.push_name = node.value;
        this.push_line = node.line;
        var mangled: str = this.mangleName(node.value);
        this.endFunctionBody(saved, ret_llvm, mangled, param_str);
        this.push_name = "";

        // Restore
        this.current_return_type = prev_return;
        this.in_function         = prev_in_func;
        this.entry_allocas       = [];
    };

    // --------------------------------------------------------
    // genClass
    // --------------------------------------------------------

    function emitLineUpdate(line: int) -> null {
        if (line > 0) {
            if (line != this.emitted_line) {
                this.emit("  call void @mocha_stack_update_line(i32 " + str(line) + ")");
                this.emitted_line = line;
            };
        };
    };

    function strPtr(s: str) -> str {
        var sp_g: str = this.freshStrGlobal(s);
        this.keep.push(sp_g);
        var sp_len: int = s.length + 1;
        var sp_r: str = "getelementptr ([" + str(sp_len) + " x i8], ptr " + sp_g + ", i32 0, i32 0)";
        this.keep.push(sp_r);
        return sp_r;
    };

    function stackPushLine(func_name: str, line: int) -> str {
        var sp_name: str = func_name;
        if (sp_name.length > 12) {
            if (sp_name.substring(0, 11) == "mocha_entry_") {
                sp_name = sp_name.substring(12, sp_name.length - 1);
            };
        };
        this.keep.push(sp_name);
        var sp_f: str = this.strPtr(sp_name);
        var sp_s: str = this.strPtr(this.source_file);
        var sp_out: str = "  call void @mocha_stack_push(i8* " + sp_f + ", i8* " + sp_s + ", i32 " + str(line) + ")";
        this.keep.push(sp_out);
        return sp_out;
    };

    function putPT(k: str, v: str) -> null {
        this.keep.push(k);
        this.keep.push(v);
        this.param_table.put(k, v);
    };

    function encodeParams(params: ASTNode[]) -> str {
        var ep_out: str = "";
        var ep_i: int = 0;
        while (ep_i < params.length) {
            var ep_p: ASTNode = params[ep_i];
            if (ep_p.value != "didLoad") {
                var ep_idx: int = -1;
                if (ep_p.left == null) {
                    ep_idx = -1;
                } else {
                    this.param_defaults.push(ep_p.left);
                    ep_idx = this.param_defaults.length - 1;
                };
                if (ep_out != "") { ep_out = ep_out + ","; };
                ep_out = ep_out + ep_p.value + "|" + str(ep_idx);
            };
            ep_i = ep_i + 1;
        };
        this.keep.push(ep_out);
        return ep_out;
    };

    function registerAllParams(program: ASTNode) -> null {
        var rp_i: int = 0;
        while (rp_i < program.children.length) {
            var rp_n: ASTNode = program.children[rp_i];
            if (rp_n.kind == "FunctionDecl") {
                if (rp_n.flag2 == false) {
                    this.putPT(rp_n.value, this.encodeParams(rp_n.params));
                };
            } else if (rp_n.kind == "ClassDecl") {
                var rp_j: int = 0;
                while (rp_j < rp_n.body.length) {
                    var rp_m: ASTNode = rp_n.body[rp_j];
                    if (rp_m.kind == "MethodDecl") {
                        this.putPT(rp_n.value + "_" + rp_m.value, this.encodeParams(rp_m.params));
                    };
                    rp_j = rp_j + 1;
                };
            };
            rp_i = rp_i + 1;
        };
    };

    function completeArgs(key: str, node: ASTNode) -> str[] {
        var ca_pos: str[] = this.collectArgs(node);
        if (key == "") { return ca_pos; };
        if (this.param_table.has(key) == false) { return ca_pos; };
        var ca_enc: str = this.param_table.get(key); this.keep.push(ca_enc);
        if (ca_enc == "") { return ca_pos; };
        var ca_params: str[] = splitComma(ca_enc);
        var ca_res: str[] = [];
        var ca_k: int = 0;
        while (ca_k < ca_pos.length) {
            ca_res.push(ca_pos[ca_k]);
            ca_k = ca_k + 1;
        };
        var ca_i: int = ca_pos.length;
        while (ca_i < ca_params.length) {
            var ca_name: str = this.fieldName(ca_params[ca_i]);
            var ca_didx: str = this.fieldType(ca_params[ca_i]);
            this.keep.push(ca_name);
            this.keep.push(ca_didx);
            var ca_nv: ASTNode = this.findNamedArg(node, ca_name);
            if (ca_nv == null) {
                if (ca_didx == "-1") {
                    break;
                };
                if (ca_didx == "") {
                    break;
                };
                ca_res.push(this.genExpr(this.param_defaults[ca_didx.toInt()]));
            } else {
                ca_res.push(this.genExpr(ca_nv));
            };
            ca_i = ca_i + 1;
        };
        return ca_res;
    };

    function genClass(node: ASTNode) -> null {
        // Register inheritance
        if (node.children.length > 0) {
            this.class_parents.put(node.value, node.children[0].value);
        };

        // Register fields
        this.registerClassFields(node.value, node.body);

        // Also collect parent fields
        if (node.children.length > 0) {
            var parent_name: str = node.children[0].value;
            if (this.class_fields.has(parent_name)) {
                var parent_encoded: str = this.class_fields.get(parent_name); this.keep.push(parent_encoded);
                var child_encoded:  str = this.class_fields.get(node.value); this.keep.push(child_encoded);
                if (parent_encoded != "" && child_encoded != "") {
                    // parents flattened (1)
                } else if (parent_encoded != "") {
                    // parents flattened (2)
                };
            };
        };

        var prev_class: str = this.current_class;
        this.current_class = node.value;

        // Pre-register all method return types
        var mi: int = 0;
        while (mi < node.body.length) {
            var member: ASTNode = node.body[mi];
            if (member.kind == "MethodDecl") {
                var mangled_name: str = node.value + "_" + member.value;
                this.putMRT(mangled_name, this.toLLVMType(member.type_str));
                if (member.value == "constructor") {
                    this.classes_with_ctors.push(node.value);
                };
            };
            mi = mi + 1;
        };

        // Generate methods
        var mj: int = 0;
        while (mj < node.body.length) {
            var member2: ASTNode = node.body[mj];
            if (member2.kind == "MethodDecl") {
                var orig_name: str = member2.value;
                member2.value = node.value + "_" + orig_name;
                this.genFunction(member2);
                member2.value = orig_name;
            };
            mj = mj + 1;
        };

        // Emit struct type declaration
        var fields_encoded: str = "";
        if (this.class_fields.has(node.value)) {
            fields_encoded = this.class_fields.get(node.value); this.keep.push(fields_encoded);
        };
        var field_list: str[] = splitComma(fields_encoded);
        var type_list: str = "";
        var fi: int = 0;
        while (fi < field_list.length) {
            if (fi > 0) { type_list = type_list + ", "; };
            type_list = type_list + this.fieldType(field_list[fi]);
            fi = fi + 1;
        };
        if (type_list == "") { type_list = "i32"; };
        this.type_declarations.push("%struct." + node.value + " = type { " + type_list + " }");

        // Inheritance delegation wrappers
        if (node.children.length > 0) {
            this.emitAllDelegations(node);
        };

        this.current_class = prev_class;
    };

    function collectInherited(class_name: str, depth: int) -> null {
        if (depth > 16) { return; };
        var ci_v: int = 0;
        while (ci_v < this.inh_visited.length) {
            if (this.inh_visited[ci_v] == class_name) { return; };
            ci_v = ci_v + 1;
        };
        this.inh_visited.push(class_name);
        if (this.class_node_index.has(class_name) == false) { return; };
        var ci_s: str = this.class_node_index.get(class_name); this.keep.push(ci_s);
        var ci_node: ASTNode = this.class_node_list[ci_s.toInt()];
        var ci_p: int = 0;
        while (ci_p < ci_node.children.length) {
            this.collectInherited(ci_node.children[ci_p].value, depth + 1);
            ci_p = ci_p + 1;
        };
        var ci_m: int = 0;
        while (ci_m < ci_node.body.length) {
            if (ci_node.body[ci_m].kind == "MethodDecl") {
                var ci_name: str = ci_node.body[ci_m].value;
                if (ci_name != "constructor") {
                    var ci_found: int = -1;
                    var ci_f: int = 0;
                    while (ci_f < this.inh_names.length) {
                        if (this.inh_names[ci_f] == ci_name) { ci_found = ci_f; };
                        ci_f = ci_f + 1;
                    };
                    if (ci_found >= 0) {
                        this.inh_owners[ci_found] = class_name;
                    } else {
                        this.inh_names.push(ci_name);
                        this.inh_owners.push(class_name);
                    };
                };
            };
            ci_m = ci_m + 1;
        };
    };

    function emitOneDelegation(child: str, owner: str, mname: str) -> null {
        if (this.class_node_index.has(owner) == false) { return; };
        var od_s: str = this.class_node_index.get(owner); this.keep.push(od_s);
        var od_node: ASTNode = this.class_node_list[od_s.toInt()];
        var od_idx: int = -1;
        var od_mi: int = 0;
        while (od_mi < od_node.body.length) {
            if (od_node.body[od_mi].kind == "MethodDecl") {
                if (od_node.body[od_mi].value == mname) { od_idx = od_mi; };
            };
            od_mi = od_mi + 1;
        };
        if (od_idx < 0) { return; };
        var od_m: ASTNode = od_node.body[od_idx];
        var od_child_func:  str = child + "_" + mname;
        var od_parent_func: str = owner + "_" + mname;
        var od_ret: str = this.toLLVMType(od_m.type_str);
        this.keep.push(od_child_func);
        this.keep.push(od_parent_func);
        this.keep.push(od_ret);
        this.putMRT(od_child_func, od_ret);

        var od_params: str = "%struct." + child + "* %self";
        var od_tail: str = "";
        var od_pi: int = 0;
        while (od_pi < od_m.params.length) {
            var od_pp: ASTNode = od_m.params[od_pi];
            var od_one: str = this.toLLVMParamType(od_pp.type_str) + " %" + od_pp.value;
            this.keep.push(od_one);
            od_params = od_params + ", " + od_one;
            od_tail = od_tail + ", " + od_one;
            od_pi = od_pi + 1;
        };

        this.emit("define " + od_ret + " @" + od_child_func + "(" + od_params + ") {");
        this.emit("entry:");
        var od_cast: str = this.emitParentView(child, owner, "%self");
        var od_args: str = "%struct." + owner + "* " + od_cast + od_tail;
        this.keep.push(od_args);
        if (od_ret == "void") {
            this.emit("  call void @" + od_parent_func + "(" + od_args + ")");
            this.emit("  ret void");
        } else {
            var od_tmp: str = this.freshTemp();
            this.emit("  " + od_tmp + " = call " + od_ret + " @" + od_parent_func + "(" + od_args + ")");
            this.emit("  ret " + od_ret + " " + od_tmp);
        };
        this.emit("}");
        this.emit("");
    };

    function emitAllDelegations(node: ASTNode) -> null {
        while (this.inh_names.length > 0)   { this.inh_names.pop(); };
        while (this.inh_owners.length > 0)  { this.inh_owners.pop(); };
        while (this.inh_visited.length > 0) { this.inh_visited.pop(); };
        this.inh_visited.push(node.value);
        var ad_p: int = 0;
        while (ad_p < node.children.length) {
            this.collectInherited(node.children[ad_p].value, 0);
            ad_p = ad_p + 1;
        };
        var ad_i: int = 0;
        while (ad_i < this.inh_names.length) {
            var ad_name:  str = this.inh_names[ad_i];
            var ad_owner: str = this.inh_owners[ad_i];
            var ad_own: bool = false;
            var ad_o: int = 0;
            while (ad_o < node.body.length) {
                if (node.body[ad_o].kind == "MethodDecl") {
                    if (node.body[ad_o].value == ad_name) { ad_own = true; };
                };
                ad_o = ad_o + 1;
            };
            if (ad_own == false) { this.emitOneDelegation(node.value, ad_owner, ad_name); };
            ad_i = ad_i + 1;
        };
    };

    function emitInheritanceDelegations(node: ASTNode, parent_name: str) -> null {
        // Find parent node
        var parent_idx: int = -1;
        var pi: int = 0;
        while (pi < this.class_node_list.length) {
            var key: str = this.class_node_index.get(this.class_node_list[pi].value); this.keep.push(key);
            if (this.class_node_list[pi].value == parent_name) {
                parent_idx = pi;
            };
            pi = pi + 1;
        };
        if (parent_idx < 0) { return; };
        var parent_node: ASTNode = this.class_node_list[parent_idx];

        // Collect own method names
        var own_methods: str[] = [];
        var oi: int = 0;
        while (oi < node.body.length) {
            if (node.body[oi].kind == "MethodDecl") {
                own_methods.push(node.body[oi].value);
            };
            oi = oi + 1;
        };

        // For each parent method not overridden, emit delegation wrapper
        var pmi: int = 0;
        while (pmi < parent_node.body.length) {
            var pmember: ASTNode = parent_node.body[pmi];
            if (pmember.kind == "MethodDecl") {
                if (pmember.value == "constructor") { pmi = pmi + 1; continue; };

                // Check if overridden
                var overridden: bool = false;
                var oi2: int = 0;
                while (oi2 < own_methods.length) {
                    if (own_methods[oi2] == pmember.value) { overridden = true; };
                    oi2 = oi2 + 1;
                };
                if (overridden) { pmi = pmi + 1; continue; };

                var child_func:  str = node.value + "_" + pmember.value;
                var parent_func: str = parent_name + "_" + pmember.value;
                var ret_type:    str = this.toLLVMType(pmember.type_str);
                this.putMRT(child_func, ret_type);

                var params_str: str = "%struct." + node.value + "* %self";
                var ppi: int = 0;
                while (ppi < pmember.params.length) {
                    var pp: ASTNode = pmember.params[ppi];
                    params_str = params_str + ", " + this.toLLVMParamType(pp.type_str) + " %" + pp.value;
                    ppi = ppi + 1;
                };

                var cast: str = this.freshTemp();
                if (ret_type == "void") {
                    this.emit("define void @" + child_func + "(" + params_str + ") {");
                    this.emit("entry:");
                    this.emit("  " + cast + " = bitcast %struct." + node.value + "* %self to %struct." + parent_name + "*");
                    var args_str: str = "%struct." + parent_name + "* " + cast;
                    var ppi2: int = 0;
                    while (ppi2 < pmember.params.length) {
                        var pp2: ASTNode = pmember.params[ppi2];
                        args_str = args_str + ", " + this.toLLVMParamType(pp2.type_str) + " %" + pp2.value;
                        ppi2 = ppi2 + 1;
                    };
                    this.emit("  call void @" + parent_func + "(" + args_str + ")");
                    this.emit("  ret void");
                } else {
                    this.emit("define " + ret_type + " @" + child_func + "(" + params_str + ") {");
                    this.emit("entry:");
                    this.emit("  " + cast + " = bitcast %struct." + node.value + "* %self to %struct." + parent_name + "*");
                    var args_str2: str = "%struct." + parent_name + "* " + cast;
                    var ppi3: int = 0;
                    while (ppi3 < pmember.params.length) {
                        var pp3: ASTNode = pmember.params[ppi3];
                        args_str2 = args_str2 + ", " + this.toLLVMParamType(pp3.type_str) + " %" + pp3.value;
                        ppi3 = ppi3 + 1;
                    };
                    var tmp: str = this.freshTemp();
                    this.emit("  " + tmp + " = call " + ret_type + " @" + parent_func + "(" + args_str2 + ")");
                    this.emit("  ret " + ret_type + " " + tmp);
                };
                this.emit("}");
                this.emitBlank();
            };
            pmi = pmi + 1;
        };
    };

    // --------------------------------------------------------
    // genExtend
    // --------------------------------------------------------

    function genExtend(node: ASTNode) -> null {
        var type_to_llvm: HashTable = HashTable();
        type_to_llvm.put("str",      "i8*");
        type_to_llvm.put("int",      "i32");
        type_to_llvm.put("vast",     "i64");
        type_to_llvm.put("float",    "double");
        type_to_llvm.put("bool",     "i8");
        type_to_llvm.put("int[]",    "%MochaArray*");
        type_to_llvm.put("float[]",  "%MochaArray*");
        type_to_llvm.put("str[]",    "%MochaArray*");
        type_to_llvm.put("bool[]",   "%MochaArray*");
        type_to_llvm.put("vast[]",   "%MochaArray*");
        type_to_llvm.put("int[][]",  "%MochaArray2D*");
        type_to_llvm.put("float[][]","%MochaArray2D*");

        var this_llvm: str = "";
        if (type_to_llvm.has(node.value)) {
            this_llvm = type_to_llvm.get(node.value);
        } else {
            this_llvm = "%struct." + node.value + "*";
        };

        var prev_class: str = this.current_class;
        this.current_class = node.value;

        var fi: int = 0;
        while (fi < node.body.length) {
            var func: ASTNode = node.body[fi];
            var method_name: str = "mocha_ext_" + this.sanitizeTypeName(node.value) + "_" + func.value;
            var ret_llvm: str = this.toLLVMType(func.type_str);
            this.putMRT(method_name, ret_llvm);

            if (func.flag2) { fi = fi + 1; continue; }; // native

            var param_str: str = this_llvm + " %this";
            var pi: int = 0;
            while (pi < func.params.length) {
                var p: ASTNode = func.params[pi];
                param_str = param_str + ", " + this.toLLVMParamType(p.type_str) + " %" + p.value;
                pi = pi + 1;
            };

            var prev_return:  str  = this.current_return_type;
            var prev_in_func: bool = this.in_function;
            this.current_return_type = ret_llvm;
            this.in_function         = true;

            this.local_ptrs        = HashTable();
            this.local_types       = HashTable();
            this.local_mocha_types = HashTable();
            this.local_name_counts = HashTable();

            var saved: int = this.beginFunctionBody();

            // Store this
            var this_ptr: str = "%this.ptr";
            this.entry_allocas.push("  " + this_ptr + " = alloca " + this_llvm);
            this.emit("  store " + this_llvm + " %this, " + this_llvm + "* " + this_ptr);
            this.local_ptrs.put("this", this_ptr); this.keep.push(this_ptr);
            this.local_types.put("this", this_llvm); this.keep.push(this_llvm);
            this.local_mocha_types.put("this", node.value);

            // Store params
            var pi2: int = 0;
            while (pi2 < func.params.length) {
                var p2: ASTNode = func.params[pi2];
                var pt:  str = this.toLLVMParamType(p2.type_str);
                var ptr: str = "%" + p2.value + ".ptr";
                this.entry_allocas.push("  " + ptr + " = alloca " + pt);
                this.emit("  store " + pt + " %" + p2.value + ", " + pt + "* " + ptr);
                this.local_ptrs.put(p2.value, ptr); this.keep.push(ptr);
                this.local_types.put(p2.value, pt); this.keep.push(pt);
                this.local_mocha_types.put(p2.value, p2.type_str);
                pi2 = pi2 + 1;
            };

            var bi: int = 0;
            while (bi < func.body.length) {
                this.genStmt(func.body[bi]);
                bi = bi + 1;
            };

            this.endFunctionBody(saved, ret_llvm, method_name, param_str);

            this.current_return_type = prev_return;
            this.in_function         = prev_in_func;
            this.entry_allocas       = [];

            fi = fi + 1;
        };

        this.current_class = prev_class;
    };

    // --------------------------------------------------------
    // genTagDecl
    // --------------------------------------------------------

    function genTagDecl(node: ASTNode) -> null {
        this.tag_types.push(node.value);

        // Emit each member as a global i32 constant
        var i: int = 0;
        while (i < node.children.length) {
            var member: str = node.children[i].value;
            var gname:  str = "@" + node.value + "__" + member;
            this.emit(gname + " = constant i32 " + str(i));
            this.putGP(node.value + "." + member, gname);
            this.putGMT(node.value + "." + member, node.value);
            i = i + 1;
        };

        // Emit .name() lookup function
        this.emit("define i8* @" + node.value + "__name(i32 %v) {");
        this.emit("entry:");
        this.emit("  switch i32 %v, label %tag_default [");
        var j: int = 0;
        while (j < node.children.length) {
            this.emit("    i32 " + str(j) + ", label %tag_case" + str(j));
            j = j + 1;
        };
        this.emit("  ]");
        var k: int = 0;
        while (k < node.children.length) {
            var mname:  str = node.children[k].value;
            var gname2: str = this.freshStrGlobal(mname);
            var mlen:   int = mname.length + 1;
            this.emit("tag_case" + str(k) + ":");
            this.emit("  ret i8* getelementptr inbounds ([" + str(mlen) + " x i8], [" + str(mlen) + " x i8]* " + gname2 + ", i32 0, i32 0)");
            k = k + 1;
        };
        var unk_gname: str = this.freshStrGlobal("unknown");
        this.emit("tag_default:");
        this.emit("  ret i8* getelementptr inbounds ([8 x i8], [8 x i8]* " + unk_gname + ", i32 0, i32 0)");
        this.emit("}");
        this.emitBlank();
    };

    // --------------------------------------------------------
    // genImport — register lib functions from manifests
    // --------------------------------------------------------

    // --------------------------------------------------------
    // .mchi manifest reader (imported libs)
    // --------------------------------------------------------

    function mchiTrim(s: str) -> str {
        var a: int = 0;
        var b: int = s.length - 1;
        var go_a: bool = true;
        while (go_a) {
            if (a > b) { go_a = false; } else {
                var ca: str = s.charAt(a);
                if (ca == " " || ca == "\r" || ca == "\n") { a = a + 1; } else { go_a = false; };
            };
        };
        var go_b: bool = true;
        while (go_b) {
            if (b < a) { go_b = false; } else {
                var cb: str = s.charAt(b);
                if (cb == " " || cb == "\r" || cb == "\n") { b = b - 1; } else { go_b = false; };
            };
        };
        if (b < a) { return ""; };
        return s.substring(a, b);
    };

    function mchiFind(s: str, pat: str, from_i: int) -> int {
        var pl: int = pat.length;
        var i: int = from_i;
        while (i + pl <= s.length) {
            if (s.substring(i, i + pl - 1) == pat) { return i; };
            i = i + 1;
        };
        return -1;
    };

    function mchiStarts(s: str, pat: str) -> bool {
        if (s.length < pat.length) { return false; };
        return s.substring(0, pat.length - 1) == pat;
    };

    function mchiAddDecl(decl: str) -> null {
        var found: bool = false;
        var k: int = 0;
        while (k < this.extra_declares.length) {
            if (this.extra_declares[k] == decl) { found = true; };
            k = k + 1;
        };
        if (found == false) { this.extra_declares.push(decl); };
    };

    function mchiParamList(params: str) -> str {
        var out: str = "";
        var ps: int = 0;
        var pi2: int = 0;
        while (pi2 <= params.length) {
            var at_end: bool = pi2 == params.length;
            if (at_end == false) {
                if (params.charAt(pi2) == ",") { at_end = true; };
            };
            if (at_end) {
                if (pi2 > ps) {
                    var piece: str = params.substring(ps, pi2 - 1);
                    var colon: int = this.mchiFind(piece, ":", 0);
                    if (colon > 0 && colon + 1 <= piece.length - 1) {
                        var ptype: str = this.mchiTrim(piece.substring(colon + 1, piece.length - 1));
                        this.keep.push(ptype);
                        var pl2: str = this.toLLVMParamType(ptype);
                        if (out != "") { out = out + ", "; };
                        out = out + pl2;
                    };
                };
                ps = pi2 + 1;
            };
            pi2 = pi2 + 1;
        };
        return out;
    };

    function mchiArrow(s: str) -> int {
        var depth: int = 0;
        var i: int = 0;
        while (i < s.length) {
            var c: str = s.charAt(i);
            if (c == "(") { depth = depth + 1; };
            if (c == ")") {
                depth = depth - 1;
                if (depth == 0) { return this.mchiFind(s, "->", i); };
            };
            i = i + 1;
        };
        return -1;
    };

    function registerMchiFunc(after: str, ext_type: str, lib_name: str) -> null {
        var lp: int = this.mchiFind(after, "(", 0);
        var ap: int = this.mchiArrow(after);
        if (lp < 1) { return; };
        if (ap < 0) { return; };
        if (ap + 2 > after.length - 1) { return; };
        var rp: int = this.mchiFind(after, ")", lp);
        if (rp < 0) { return; };
        var fname: str = this.mchiTrim(after.substring(0, lp - 1));
        var params: str = "";
        if (rp > lp + 1) { params = after.substring(lp + 1, rp - 1); };
        var ret_part: str = this.mchiTrim(after.substring(ap + 2, after.length - 1));
        var native_c: str = "";
        var ret_type: str = ret_part;
        var np: int = this.mchiFind(ret_part, " native ", 0);
        if (np > 0) {
            ret_type = this.mchiTrim(ret_part.substring(0, np - 1));
            native_c = this.mchiTrim(ret_part.substring(np + 8, ret_part.length - 1));
        };
        var llvm_ret: str = this.toLLVMType(ret_type);
        if (native_c != "" && ret_type == "null") { llvm_ret = "i8*"; };
        var p_llvm: str = this.mchiParamList(params);
        this.keep.push(fname);
        this.keep.push(native_c);
        this.keep.push(llvm_ret);

        if (ext_type == "") {
            var actual: str = this.mangleName(fname);
            if (native_c != "") { actual = native_c; };
            var enc: str = actual + "|" + llvm_ret;
            var qkey: str = lib_name + "." + fname;
            this.keep.push(actual);
            this.keep.push(enc);
            this.keep.push(qkey);
            this.putLF(fname, enc);
            this.putLF(qkey, enc);
            if (this.mchi_alias != "") { this.putLF(this.mchi_alias + "." + fname, enc); };
            this.mchiAddDecl("declare " + llvm_ret + " @" + actual + "(" + p_llvm + ")");
            this.putMRT(fname, llvm_ret);
            this.putMRT(actual, llvm_ret);
            this.keep.push(ret_type);
            this.func_mocha_ret.put(fname, ret_type);
            return;
        };

        var sanitized: str = this.sanitizeTypeName(ext_type);
        var ext_key: str = "mocha_ext_" + sanitized + "_" + fname;
        var c_name: str = ext_key;
        if (native_c != "") { c_name = native_c; };
        this.keep.push(ext_key);
        this.keep.push(c_name);
        this.putMRT(c_name, llvm_ret);
        this.putMRT(ext_key, llvm_ret);
        this.ext_native_names.put(ext_key, c_name);
        var this_llvm: str = this.toLLVMType(ext_type);
        this.keep.push(this_llvm);
        var all_params: str = this_llvm;
        if (p_llvm != "") { all_params = this_llvm + ", " + p_llvm; };
        this.mchiAddDecl("declare " + llvm_ret + " @" + c_name + "(" + all_params + ")");
    };

    function putLC(k: str, v: str) -> null {
        this.keep.push(k);
        this.keep.push(v);
        this.lib_consts.put(k, v);
    };

    function mchiParamNames(params: str) -> str {
        var pn_out: str = "";
        var pn_s: int = 0;
        var pn_i: int = 0;
        while (pn_i <= params.length) {
            var pn_end: bool = pn_i == params.length;
            if (pn_end == false) {
                if (params.charAt(pn_i) == ",") { pn_end = true; };
            };
            if (pn_end) {
                if (pn_i > pn_s) {
                    var pn_piece: str = params.substring(pn_s, pn_i - 1);
                    var pn_colon: int = this.mchiFind(pn_piece, ":", 0);
                    if (pn_colon > 0) {
                        var pn_name: str = this.mchiTrim(pn_piece.substring(0, pn_colon - 1));
                        if (pn_out != "") { pn_out = pn_out + ","; };
                        pn_out = pn_out + pn_name + "|-1";
                    };
                };
                pn_s = pn_i + 1;
            };
            pn_i = pn_i + 1;
        };
        this.keep.push(pn_out);
        return pn_out;
    };

    function addOpaqueType(cls: str) -> null {
        var ot_pre: str = "%struct." + cls + " = ";
        this.keep.push(ot_pre);
        var ot_i: int = 0;
        while (ot_i < this.type_declarations.length) {
            if (this.mchiStarts(this.type_declarations[ot_i], ot_pre)) { return; };
            ot_i = ot_i + 1;
        };
        this.type_declarations.push("%struct." + cls + " = type opaque");
    };

    function addLibField(cls: str, fname: str, ftype: str) -> null {
        var lf_llvm: str = this.toLLVMType(ftype);
        var lf_have_l: str = "";
        var lf_have_m: str = "";
        if (this.class_fields.has(cls)) { lf_have_l = this.class_fields.get(cls); this.keep.push(lf_have_l); };
        if (this.class_mocha_fields.has(cls)) { lf_have_m = this.class_mocha_fields.get(cls); this.keep.push(lf_have_m); };
        if (lf_have_l != "") {
            var lf_parts: str[] = splitComma(lf_have_l);
            var lf_i: int = 0;
            while (lf_i < lf_parts.length) {
                if (this.fieldName(lf_parts[lf_i]) == fname) { return; };
                lf_i = lf_i + 1;
            };
        };
        var lf_new_l: str = fname + "|" + lf_llvm;
        var lf_new_m: str = fname + "|" + ftype;
        if (lf_have_l != "") { lf_new_l = lf_have_l + "," + lf_new_l; };
        if (lf_have_m != "") { lf_new_m = lf_have_m + "," + lf_new_m; };
        this.keep.push(lf_new_l);
        this.keep.push(lf_new_m);
        this.putCF(cls, lf_new_l);
        this.putCMF(cls, lf_new_m);
    };

    function addTagType(name: str) -> null {
        var at_i: int = 0;
        while (at_i < this.tag_types.length) {
            if (this.tag_types[at_i] == name) { return; };
            at_i = at_i + 1;
        };
        this.keep.push(name);
        this.tag_types.push(name);
    };

    function mchiClassLine(rest: str) -> null {
        var cl_fld: int = this.mchiFind(rest, " field ", 0);
        var cl_fn:  int = this.mchiFind(rest, " function ", 0);
        if (cl_fld < 0 && cl_fn < 0) { this.addOpaqueType(this.mchiTrim(rest)); return; };

        if (cl_fld > 0) {
            var cl_cls: str = this.mchiTrim(rest.substring(0, cl_fld - 1));
            if (cl_fld + 7 > rest.length - 1) { return; };
            var cl_f: str = this.mchiTrim(rest.substring(cl_fld + 7, rest.length - 1));
            var cl_colon: int = this.mchiFind(cl_f, ":", 0);
            if (cl_colon < 1) { return; };
            if (cl_colon + 1 > cl_f.length - 1) { return; };
            var cl_fname: str = this.mchiTrim(cl_f.substring(0, cl_colon - 1));
            var cl_ftype: str = this.mchiTrim(cl_f.substring(cl_colon + 1, cl_f.length - 1));
            this.keep.push(cl_cls);
            this.keep.push(cl_fname);
            this.keep.push(cl_ftype);
            this.addLibField(cl_cls, cl_fname, cl_ftype);
            return;
        };

        if (cl_fn > 0) {
            var cm_cls: str = this.mchiTrim(rest.substring(0, cl_fn - 1));
            if (cl_fn + 10 > rest.length - 1) { return; };
            var cm_after: str = rest.substring(cl_fn + 10, rest.length - 1);
            var cm_lp: int = this.mchiFind(cm_after, "(", 0);
            var cm_ap: int = this.mchiArrow(cm_after);
            if (cm_lp < 1) { return; };
            if (cm_ap < 0) { return; };
            if (cm_ap + 2 > cm_after.length - 1) { return; };
            var cm_rp: int = this.mchiFind(cm_after, ")", cm_lp);
            if (cm_rp < 0) { return; };
            var cm_name: str = this.mchiTrim(cm_after.substring(0, cm_lp - 1));
            var cm_params: str = "";
            if (cm_rp > cm_lp + 1) { cm_params = cm_after.substring(cm_lp + 1, cm_rp - 1); };
            var cm_ret: str = this.mchiTrim(cm_after.substring(cm_ap + 2, cm_after.length - 1));
            var cm_np: int = this.mchiFind(cm_ret, " native ", 0);
            if (cm_np > 0) { cm_ret = this.mchiTrim(cm_ret.substring(0, cm_np - 1)); };
            var cm_llvm: str = this.toLLVMType(cm_ret);
            var cm_pl: str = this.mchiParamList(cm_params);
            var cm_key: str = cm_cls + "_" + cm_name;
            this.keep.push(cm_cls);
            this.keep.push(cm_name);
            this.keep.push(cm_llvm);
            this.keep.push(cm_key);
            this.addOpaqueType(cm_cls);
            this.putMRT(cm_key, cm_llvm);
            var cm_decl: str = "declare " + cm_llvm + " @" + cm_key + "(%struct." + cm_cls + "*";
            if (cm_pl != "") { cm_decl = cm_decl + ", " + cm_pl; };
            cm_decl = cm_decl + ")";
            this.keep.push(cm_decl);
            this.mchiAddDecl(cm_decl);
            this.putPT(cm_key, this.mchiParamNames(cm_params));
            return;
        };
    };

    function mchiCtorLine(line: str) -> null {
        if (line.length <= 8) { return; };
        var ct_rest: str = this.mchiTrim(line.substring(8, line.length - 1));
        var ct_lp: int = this.mchiFind(ct_rest, "(", 0);
        if (ct_lp < 1) { return; };
        var ct_rp: int = -1;
        var ct_k: int = ct_rest.length - 1;
        while (ct_k > ct_lp) {
            if (ct_rest.charAt(ct_k) == ")") { ct_rp = ct_k; break; };
            ct_k = ct_k - 1;
        };
        if (ct_rp < 0) { return; };
        var ct_name: str = this.mchiTrim(ct_rest.substring(0, ct_lp - 1));
        var ct_params: str = "";
        if (ct_rp > ct_lp + 1) { ct_params = ct_rest.substring(ct_lp + 1, ct_rp - 1); };
        var ct_pl: str = this.mchiParamList(ct_params);
        var ct_key: str = ct_name + "_constructor";
        this.keep.push(ct_name);
        this.keep.push(ct_key);
        var ct_decl: str = "declare void @" + ct_key + "(%struct." + ct_name + "*";
        if (ct_pl != "") { ct_decl = ct_decl + ", " + ct_pl; };
        ct_decl = ct_decl + ")";
        this.keep.push(ct_decl);
        this.mchiAddDecl(ct_decl);
        this.addOpaqueType(ct_name);
        this.putMRT(ct_key, "void");
        this.putPT(ct_key, this.mchiParamNames(ct_params));
        var ct_have: bool = false;
        var ct_i: int = 0;
        while (ct_i < this.classes_with_ctors.length) {
            if (this.classes_with_ctors[ct_i] == ct_name) { ct_have = true; };
            ct_i = ct_i + 1;
        };
        if (ct_have == false) { this.classes_with_ctors.push(ct_name); };
    };

    function mchiDefaultLine(line: str) -> null {
        if (line.length < 13) { return; };
        var df_rest: str = this.mchiTrim(line.substring(11, line.length - 1));
        var df_eq: int = this.mchiFind(df_rest, " = ", 0);
        if (df_eq < 1) { return; };
        var df_head: str = df_rest.substring(0, df_eq - 1);
        var df_vt: str = this.mchiTrim(df_rest.substring(df_eq + 3, df_rest.length - 1));
        var df_sp: int = this.mchiFind(df_head, " ", 0);
        if (df_sp < 1) { return; };
        var df_cm: str = this.mchiTrim(df_head.substring(0, df_sp - 1));
        var df_pn: str = this.mchiTrim(df_head.substring(df_sp + 1, df_head.length - 1));
        var df_vs: int = this.mchiFind(df_vt, " ", 0);
        if (df_vs < 1) { return; };
        var df_val: str = df_vt.substring(0, df_vs - 1);
        var df_ty: str = this.mchiTrim(df_vt.substring(df_vs + 1, df_vt.length - 1));
        if (df_ty != "i8") { return; };
        var df_dot: int = this.mchiFind(df_cm, ".", 0);
        if (df_dot < 1) { return; };
        var df_key: str = df_cm.substring(0, df_dot - 1) + "_" + df_cm.substring(df_dot + 1, df_cm.length - 1);
        this.keep.push(df_key);
        this.keep.push(df_pn);
        if (this.param_table.has(df_key) == false) { return; };
        var df_enc: str = this.param_table.get(df_key); this.keep.push(df_enc);
        var df_node: ASTNode = ASTNode();
        df_node.kind = "BoolLiteral";
        df_node.bool_val = df_val != "0";
        this.param_defaults.push(df_node);
        var df_idx: int = this.param_defaults.length - 1;
        var df_parts: str[] = splitComma(df_enc);
        var df_out: str = "";
        var df_i: int = 0;
        while (df_i < df_parts.length) {
            var df_piece: str = df_parts[df_i];
            if (this.fieldName(df_piece) == df_pn) { df_piece = df_pn + "|" + str(df_idx); };
            if (df_out != "") { df_out = df_out + ","; };
            df_out = df_out + df_piece;
            df_i = df_i + 1;
        };
        this.putPT(df_key, df_out);
    };

    function loadMchiLine(raw: str, lib_name: str) -> null {
        var line: str = this.mchiTrim(raw);
        if (line.length < 2) { return; };

        if (this.mchiStarts(line, "// mocha-lib-deps:")) {
            if (line.length <= 18) { return; };
            var deps: str = this.mchiTrim(line.substring(18, line.length - 1));
            var ds: int = 0;
            var di2: int = 0;
            while (di2 <= deps.length) {
                var dend: bool = di2 == deps.length;
                if (dend == false) {
                    if (deps.charAt(di2) == ",") { dend = true; };
                };
                if (dend) {
                    if (di2 > ds) {
                        var dn: str = this.mchiTrim(deps.substring(ds, di2 - 1));
                        this.keep.push(dn);
                        if (dn.length > 0) {
                            var sv_alias: str = this.mchi_alias;
                            this.mchi_alias = "";
                            this.loadMchi(dn);
                            this.mchi_alias = sv_alias;
                        };
                    };
                    ds = di2 + 1;
                };
                di2 = di2 + 1;
            };
            return;
        };

        if (this.mchiStarts(line, "// ctor ")) {
            this.mchiCtorLine(line);
            return;
        };
        if (this.mchiStarts(line, "// default ")) {
            this.mchiDefaultLine(line);
            return;
        };
        if (this.mchiStarts(line, "//")) { return; };
        if (line.charAt(line.length - 1) == ";") {
            line = this.mchiTrim(line.substring(0, line.length - 2));
        };

        if (this.mchiStarts(line, "const ")) {
            var cn_rest: str = "";
            if (line.length > 6) { cn_rest = line.substring(6, line.length - 1); };
            var cn_colon: int = this.mchiFind(cn_rest, ":", 0);
            var cn_eq:    int = this.mchiFind(cn_rest, "=", 0);
            if (cn_colon > 0 && cn_eq > cn_colon + 1) {
                var cn_name: str = this.mchiTrim(cn_rest.substring(0, cn_colon - 1));
                var cn_type: str = this.mchiTrim(cn_rest.substring(cn_colon + 1, cn_eq - 1));
                var cn_val:  str = "";
                if (cn_eq + 1 <= cn_rest.length - 1) {
                    cn_val = this.mchiTrim(cn_rest.substring(cn_eq + 1, cn_rest.length - 1));
                };
                var cn_llvm: str = this.toLLVMType(cn_type);
                if (cn_llvm == "double") {
                    if (this.mchiFind(cn_val, ".", 0) < 0) {
                        var cn_e: int = this.mchiFind(cn_val, "e", 0);
                        if (cn_e < 0) { cn_e = this.mchiFind(cn_val, "E", 0); };
                        if (cn_e > 0) {
                            cn_val = cn_val.substring(0, cn_e - 1) + ".0" + cn_val.substring(cn_e, cn_val.length - 1);
                        };
                    };
                };
                if (cn_llvm == "i8") {
                    if (cn_val == "true")  { cn_val = "1"; };
                    if (cn_val == "false") { cn_val = "0"; };
                };
                this.keep.push(cn_name);
                this.keep.push(cn_llvm);
                this.keep.push(cn_val);
                if (cn_llvm == "double" || cn_llvm == "i32" || cn_llvm == "i64" || cn_llvm == "i8") {
                    var cn_enc: str = cn_val + "|" + cn_llvm;
                    this.putLC(cn_name, cn_enc);
                };
            };
            return;
        };
        if (this.mchiStarts(line, "function ")) {
            if (line.length > 9) {
                this.registerMchiFunc(line.substring(9, line.length - 1), "", lib_name);
            };
            return;
        };

        if (this.mchiStarts(line, "tag ")) {
            var tg_open:  int = this.mchiFind(line, "{", 0);
            var tg_close: int = this.mchiFind(line, "}", 0);
            if (tg_open > 4 && tg_close > tg_open) {
                var tg_name: str = this.mchiTrim(line.substring(4, tg_open - 1));
                this.keep.push(tg_name);
                this.addTagType(tg_name);
                this.mchiAddDecl("declare i8* @" + tg_name + "__name(i32)");
                if (tg_close > tg_open + 1) {
                    var tg_mem: str = line.substring(tg_open + 1, tg_close - 1);
                    var tg_s: int = 0;
                    var tg_i: int = 0;
                    while (tg_i <= tg_mem.length) {
                        var tg_end: bool = tg_i == tg_mem.length;
                        if (tg_end == false) {
                            if (tg_mem.charAt(tg_i) == ",") { tg_end = true; };
                        };
                        if (tg_end) {
                            if (tg_i > tg_s) {
                                var tg_m: str = this.mchiTrim(tg_mem.substring(tg_s, tg_i - 1));
                                if (tg_m != "") {
                                    var tg_decl: str = "@" + tg_name + "__" + tg_m + " = external constant i32";
                                    this.keep.push(tg_decl);
                                    this.mchiAddDecl(tg_decl);
                                    var tg_gp_key: str = tg_name + "." + tg_m;
                                    var tg_gp_val: str = "@" + tg_name + "__" + tg_m;
                                    this.keep.push(tg_gp_key);
                                    this.keep.push(tg_gp_val);
                                    this.putGP(tg_gp_key, tg_gp_val);
                                    this.putGMT(tg_gp_key, tg_name);
                                };
                            };
                            tg_s = tg_i + 1;
                        };
                        tg_i = tg_i + 1;
                    };
                };
            };
            return;
        };
        if (this.mchiStarts(line, "class ")) {
            if (line.length > 6) { this.mchiClassLine(line.substring(6, line.length - 1)); };
            return;
        };
        if (this.mchiStarts(line, "extend ")) {
            var rest: str = line.substring(7, line.length - 1);
            var sp: int = this.mchiFind(rest, " ", 0);
            var fpos: int = this.mchiFind(rest, "function ", 0);
            if (sp > 0 && fpos > 0) {
                var ext_type: str = rest.substring(0, sp - 1);
                this.keep.push(ext_type);
                if (fpos + 9 <= rest.length - 1) {
                    this.registerMchiFunc(rest.substring(fpos + 9, rest.length - 1), ext_type, lib_name);
                };
            };
            return;
        };
    };

    function loadMchi(lib_name: str) -> null {
        if (this.lib_seen.has(lib_name)) { return; };
        this.keep.push(lib_name);
        this.lib_seen.put(lib_name, "1");
        var mpath: str = "../lib/" + lib_name + ".mchi";
        this.keep.push(mpath);
        var has_m: bool = exists(mpath);
        if (has_m == false) { return; };
        var mf: File = open(mpath, "read");
        var mtext: str = mf.read();
        mf.close();
        var mlen: int = mtext.length;
        var mpos: int = 0;
        var mstart: int = 0;
        while (mpos <= mlen) {
            var is_nl: bool = mpos == mlen;
            if (is_nl == false) {
                if (mtext.charAt(mpos) == "\n") { is_nl = true; };
            };
            if (is_nl) {
                if (mpos > mstart) {
                    var mline: str = mtext.substring(mstart, mpos - 1);
                    this.keep.push(mline);
                    this.loadMchiLine(mline, lib_name);
                };
                mstart = mpos + 1;
            };
            mpos = mpos + 1;
        };
    };

    function loadImports(program: ASTNode) -> null {
        var imi: int = 0;
        while (imi < program.children.length) {
            var imn: ASTNode = program.children[imi];
            if (imn.kind == "ImportStmt") {
                if (imn.type_str != "" && this.mchiIsMch(imn.type_str) == false) {
                    this.mchi_alias = imn.extra;
                    this.loadMchi(imn.type_str);
                    this.mchi_alias = "";
                };
            };
            imi = imi + 1;
        };
    };

    function mchiIsMch(src: str) -> bool {
        if (src.length > 4) {
            if (src.substring(src.length - 4, src.length - 1) == ".mch") { return true; };
        };
        return false;
    };

    function genImport(node: ASTNode) -> null {
        // imports are handled at a higher level
        // lib_functions get populated during the pre-pass
    };
};