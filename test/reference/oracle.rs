//! Independent reference adapter; see PROVENANCE.json and README.md.
#![allow(dead_code)]

#[path = "upstream/ast.rs"]
mod ast;
#[path = "upstream/jstar/ir.rs"]
mod ir;
#[path = "upstream/jstar/mod.rs"]
mod jstar;
#[path = "../../morphlex-src/lexer.rs"]
mod lexer;
#[path = "../../morphlex-src/morphology.rs"]
mod morphology;
#[path = "../../morphlex-src/semantics.rs"]
mod semantics;
#[path = "upstream/types.rs"]
mod types;
#[path = "upstream/vectorizer.rs"]
mod vectorizer;

use jstar::grammar::*;
use jstar::token_map::*;
use jstar::{grammar, token_map};
use std::fmt::Write as _;
use std::io::Read;
use types::*;

fn fnv1a(text: &str) -> i32 {
    text.bytes().fold(0x811c9dc5u32, |value, byte| {
        (value ^ u32::from(byte)).wrapping_mul(0x01000193)
    }) as i32
}

pub fn compile(input: &str) -> MorphResult<(Vec<String>, Vec<TokenVector>)> {
    let tokens = lexer::lex(input)?;
    let morphs = morphology::analyze(&tokens)?;
    let tree = ast::build(&morphs)?;
    let nodes = semantics::annotate(&tree)?;
    let vectors = vectorizer::vectorize(&nodes)?;
    fn collect(node: &AstNode, out: &mut Vec<String>) {
        match node {
            AstNode::Word(word) => out.push(word.analysis.lemma.clone()),
            AstNode::Phrase(phrase) => {
                for child in &phrase.children {
                    collect(child, out);
                }
            }
            AstNode::Sentence(children) | AstNode::Document(children) => {
                for child in children {
                    collect(child, out);
                }
            }
        }
    }
    let mut lemmas = Vec::new();
    for node in &nodes {
        collect(&node.ast, &mut lemmas);
    }
    Ok((lemmas, vectors))
}

fn category_code(category: TokenCategory) -> (u8, u8) {
    match category {
        TokenCategory::Operation(value) => (0, value as u8),
        TokenCategory::Data => (1, 0),
        TokenCategory::TypeModifier(value) => (2, value as u8),
        TokenCategory::ExecModifier(value) => (3, value as u8),
        TokenCategory::Addressing(value) => (4, value as u8),
        TokenCategory::Scope(value) => (5, value as u8),
        TokenCategory::ControlFlow(value) => (6, value as u8),
        TokenCategory::Register(value) => (7, value as u8),
        TokenCategory::Literal => (8, 0),
        TokenCategory::FunctionDef => (9, 0),
        TokenCategory::BlockEnd => (10, 0),
        TokenCategory::InlineAssembly => (11, 0),
        TokenCategory::PhysicalRegister => (12, 0),
        TokenCategory::Ignored => (13, 0),
    }
}

fn type_code(ty: JStarType) -> String {
    match ty {
        JStarType::Boolean => "00".into(),
        JStarType::Byte => "01".into(),
        JStarType::Short => "02".into(),
        JStarType::Int => "03".into(),
        JStarType::Long => "04".into(),
        JStarType::Float => "05".into(),
        JStarType::Double => "06".into(),
        JStarType::Char => "07".into(),
        JStarType::Void => "08".into(),
        JStarType::Array(size) => format!("09[{size}]"),
    }
}

fn line(depth: usize, text: String) {
    println!("{}{text}", "  ".repeat(depth));
}

fn operand(value: &JStarOperand, depth: usize) {
    let text = match value {
        JStarOperand::Variable {
            name,
            scope,
            modifiers,
        } => {
            assert!(modifiers.is_empty(), "raw mode has no type modifiers");
            format!("O VAR name={name} scope={:02x} mods=-", *scope as u8)
        }
        JStarOperand::Immediate(value) => format!("O IMM {value}"),
        JStarOperand::Register(value) => format!("O REG {:02x}", *value as u8),
        JStarOperand::PhysicalRegister(name) => format!("O PHYSREG {name}"),
        JStarOperand::Argument(index) => format!("O ARG {index}"),
        JStarOperand::StringLiteral(text) => format!("O STR {text}"),
        JStarOperand::Addressed { mode, target } => {
            line(depth, format!("O ADDR mode={:02x}", *mode as u8));
            operand(target, depth + 1);
            return;
        }
    };
    line(depth, text);
}

fn typed_operand(value: &TypedOperand, depth: usize) {
    let ty = type_code(value.ty());
    let text = match value {
        TypedOperand::Variable { name, scope, .. } => {
            format!("O VAR name={name} scope={:02x} ty={ty}", *scope as u8)
        }
        TypedOperand::Immediate(value, _) => format!("O IMM {value} ty={ty}"),
        TypedOperand::Register(value, _) => format!("O REG {:02x} ty={ty}", *value as u8),
        TypedOperand::PhysicalRegister { name, .. } => format!("O PHYSREG {name} ty={ty}"),
        TypedOperand::Argument(index, _) => format!("O ARG {index} ty={ty}"),
        TypedOperand::StringLiteral(text) => format!("O STR {text} ty={ty}"),
        TypedOperand::Addressed { mode, target, .. } => {
            line(depth, format!("O ADDR mode={:02x} ty={ty}", *mode as u8));
            typed_operand(target, depth + 1);
            return;
        }
    };
    line(depth, text);
}

fn statement(value: &JStarStatement, depth: usize) {
    match value {
        JStarStatement::Execute { op, operands } => {
            line(depth, format!("S EXEC op={:02x}", *op as u8));
            for value in operands {
                operand(value, depth + 1);
            }
        }
        JStarStatement::Declare {
            scope,
            name,
            ty,
            size,
        } => {
            let size = size.map(|n| n.to_string()).unwrap_or_else(|| "-".into());
            let ty = match ty {
                JStarType::Array(_) => "09".to_owned(),
                _ => type_code(*ty),
            };
            line(
                depth,
                format!(
                    "S DECL scope={:02x} ty={} size={size} name={name}",
                    *scope as u8, ty
                ),
            );
        }
        JStarStatement::ControlFlow {
            kind,
            condition,
            body,
            else_body,
        } => {
            line(depth, format!("S CF kind={:02x}", *kind as u8));
            if matches!(kind, FlowKind::Conditional | FlowKind::Loop) {
                line(depth + 1, "COND".into());
                match condition {
                    Some(condition) => statement(condition, depth + 2),
                    None => line(depth + 2, "-".into()),
                }
            }
            line(depth + 1, "BODY".into());
            for value in body {
                statement(value, depth + 2);
            }
            line(depth + 1, "ELSE".into());
            for value in else_body {
                statement(value, depth + 2);
            }
        }
        JStarStatement::Return { value } => {
            line(
                depth,
                if value.is_some() { "S RET" } else { "S RET -" }.into(),
            );
            if let Some(value) = value {
                operand(value, depth + 1);
            }
        }
        JStarStatement::FunctionDef {
            name,
            params,
            body,
            return_type,
        } => {
            line(
                depth,
                format!("S FUNCDEF name={name} ret={}", type_code(*return_type)),
            );
            for (name, ty) in params {
                line(
                    depth + 1,
                    format!("PARAM name={name} ty={}", type_code(*ty)),
                );
            }
            line(depth + 1, "BODY".into());
            for value in body {
                statement(value, depth + 2);
            }
        }
        JStarStatement::InlineAssembly(text) => line(depth, format!("S INLINEASM {text}")),
        JStarStatement::Nop => line(depth, "S NOP".into()),
        JStarStatement::Label(_) => panic!("Labels are unreachable in raw parsing"),
    }
}

fn typed_statement(value: &TypedStatement, depth: usize) {
    match value {
        TypedStatement::Execute {
            op,
            operands,
            result_type,
        } => {
            line(
                depth,
                format!(
                    "T EXEC op={:02x} ret={}",
                    *op as u8,
                    type_code(*result_type)
                ),
            );
            for value in operands {
                typed_operand(value, depth + 1);
            }
        }
        TypedStatement::Declare {
            scope,
            name,
            ty,
            size,
        } => {
            let size = size.map(|n| n.to_string()).unwrap_or_else(|| "-".into());
            line(
                depth,
                format!(
                    "T DECL scope={:02x} ty={} size={size} name={name}",
                    *scope as u8,
                    type_code(*ty)
                ),
            );
        }
        TypedStatement::ControlFlow {
            kind,
            condition,
            body,
            else_body,
        } => {
            line(depth, format!("T CF kind={:02x}", *kind as u8));
            if matches!(kind, FlowKind::Conditional | FlowKind::Loop) {
                line(depth + 1, "COND".into());
                match condition {
                    Some(condition) => typed_statement(condition, depth + 2),
                    None => line(depth + 2, "-".into()),
                }
            }
            line(depth + 1, "BODY".into());
            for value in body {
                typed_statement(value, depth + 2);
            }
            line(depth + 1, "ELSE".into());
            for value in else_body {
                typed_statement(value, depth + 2);
            }
        }
        TypedStatement::Return { value, ty } => {
            let suffix = if value.is_some() { "" } else { " -" };
            line(depth, format!("T RET ty={}{suffix}", type_code(*ty)));
            if let Some(value) = value {
                typed_operand(value, depth + 1);
            }
        }
        TypedStatement::FunctionDef {
            name,
            params,
            body,
            return_type,
        } => {
            line(
                depth,
                format!("T FUNCDEF name={name} ret={}", type_code(*return_type)),
            );
            for (name, ty) in params {
                line(
                    depth + 1,
                    format!("PARAM name={name} ty={}", type_code(*ty)),
                );
            }
            line(depth + 1, "BODY".into());
            for value in body {
                typed_statement(value, depth + 2);
            }
        }
        TypedStatement::InlineAssembly(text) => line(depth, format!("T INLINEASM {text}")),
        TypedStatement::Nop => line(depth, "T NOP".into()),
        TypedStatement::Label(_) => panic!("Labels are unreachable in raw parsing"),
    }
}

fn ir_value(value: &ir::IrValue) -> Result<String, Box<dyn std::error::Error>> {
    match value {
        ir::IrValue::Imm(n) => Ok(format!("i:{n}")),
        ir::IrValue::Reg(n) => Ok(format!("r:{n}")),
        _ => Err("value outside IR v1 dump contract".into()),
    }
}

fn ir_dump(program: &ir::IrProgram) -> Result<String, Box<dyn std::error::Error>> {
    if program.functions.len() != 1
        || !program.string_data.is_empty()
        || !program.global_data.is_empty()
        || !program.global_vars.is_empty()
        || !program.global_vregs.is_empty()
    {
        return Err("program outside IR v1 dump contract".into());
    }
    let function = &program.functions[0];
    if function.name != "_start"
        || function.blocks.len() != 1
        || function.param_count != 0
        || !function.param_vregs.is_empty()
        || function.blocks[0].label != "entry"
    {
        return Err("function outside IR v1 dump contract".into());
    }
    let mut dump = String::from("irprogram v=1\n");
    writeln!(
        dump,
        "function _start ret={} next={}",
        type_code(function.return_type),
        function.next_vreg
    )?;
    dump.push_str("block entry\n");
    let block = &function.blocks[0];
    for instruction in &block.instructions {
        match instruction {
            ir::IrInst::BinOp {
                dest,
                op,
                lhs,
                rhs,
                ty,
            } if (*op as u8) <= 3 => {
                writeln!(
                    dump,
                    "bin dest={dest} op={:02x} ty={} lhs={} rhs={}",
                    *op as u8,
                    type_code(*ty),
                    ir_value(lhs)?,
                    ir_value(rhs)?
                )?;
            }
            ir::IrInst::UnaryOp { dest, op, src, ty } if *op == ir::IrUnaryOp::Neg => {
                writeln!(
                    dump,
                    "un dest={dest} op={:02x} ty={} src={}",
                    *op as u8,
                    type_code(*ty),
                    ir_value(src)?
                )?;
            }
            ir::IrInst::Nop => dump.push_str("nop\n"),
            _ => return Err("instruction outside IR v1 dump contract".into()),
        }
    }
    match &block.terminator {
        ir::Terminator::Return(Some(value)) => writeln!(dump, "return {}", ir_value(value)?)?,
        ir::Terminator::Return(None) => dump.push_str("return -\n"),
        ir::Terminator::Halt(ir::IrValue::Imm(0)) => dump.push_str("halt i:0\n"),
        _ => return Err("terminator outside IR v1 dump contract".into()),
    }
    Ok(dump)
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mode = std::env::args().nth(1).ok_or("missing mode")?;
    let mut source = String::new();
    std::io::stdin().read_to_string(&mut source)?;
    if mode == "morphology" {
        let (_, vectors) = compile(&source.to_ascii_lowercase())?;
        for value in vectors {
            println!(
                "{:08x}:{:08x}:{:08x}:{:08x}:{:08x}",
                value.id as u32,
                value.lemma_id as u32,
                value.pos as u32,
                value.role as u32,
                value.morph as u16
            );
        }
        return Ok(());
    }
    let (lemmas, vectors) = jstar::tokenize_jstar_raw(&source)?;
    if mode == "raw" {
        for (lemma, value) in lemmas.iter().zip(&vectors) {
            let (category, sub) = category_code(jstar::token_map::resolve(value, lemma));
            println!(
                "{:08x}:{:08x}:{:08x}:{:08x}:{:08x}:{:08x}:{:08x}",
                value.id as u32,
                value.lemma_id as u32,
                value.pos as u32,
                value.role as u32,
                value.morph as u16,
                category,
                sub
            );
        }
        return Ok(());
    }
    let program = jstar::parser::parse(&lemmas, &lemmas, &vectors)?;
    match mode.as_str() {
        "parser" => {
            println!("program");
            for value in &program.statements {
                statement(value, 1);
            }
        }
        "typed" => {
            println!("tprogram");
            for value in &jstar::typechecker::check(&program)?.statements {
                typed_statement(value, 1);
            }
        }
        "ir" => {
            let typed = jstar::typechecker::check(&program)?;
            print!("{}", ir_dump(&ir::lower(&typed)?)?);
        }
        _ => return Err(format!("unknown mode: {mode}").into()),
    }
    Ok(())
}
