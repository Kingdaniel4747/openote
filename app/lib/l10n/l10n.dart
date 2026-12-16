// Adapter for the maths code taken from upstream (E1–E5): the same names as
// upstream's generated `L`, backed by our English-keyed [tr] table, so German
// texts live in app_strings.dart like every other string. Generated from
// upstream's app_en.arb; add a getter when a copied file needs one.
import 'package:flutter/widgets.dart';

import 'app_strings.dart';

class L {
  const L._(this._c);
  final BuildContext? _c;

  static L of(BuildContext context) => L._(context);

  /// English, for places with no widget context (exporters).
  static const L english = L._(null);

  String _tr(String s) => _c == null ? s : tr(_c, s);

  String listAnd(Object first, Object last) =>
      _f('{first} and {last}', {'first': first, 'last': last});
  String get listSep => ', ';

  String _t(String s) => s.isEmpty ? s : _tr(s);
  String _f(String s, Map<String, Object> args) {
    var out = _tr(s);
    args.forEach((k, v) => out = out.replaceAll('{$k}', '$v'));
    return out;
  }

  String get barEquationBadge => _t('Equation');
  String get barMore => _t('More');
  String get commonCopy => _t('Copy');
  String get commonDone => _t('Done');
  String get insertEquation => _t('Equation');
  String get mathActivateToEdit => _t('Activate to edit');
  String get mathAsDecimal => _t('As a decimal');
  String get mathAsFraction => _t('As a fraction');
  String get mathAuto => _t('Auto');
  String get mathBackToButtons => _t('Back to the buttons');
  String mathBadNumber(Object text) => _f('“{text}” isn’t a number.', {'text': text});
  String get mathButtonsCantShow => _t('The buttons can’t show this, so it stays as LaTeX.');
  String mathButtonsCantShowBit(Object bit) => _f('The buttons can’t show “{bit}” yet, so it stays as LaTeX.', {'bit': bit});
  String get mathCantRead => _t('Couldn’t read that.');
  String get mathCantShow => _t('Openote can’t show this equation yet. The maths is saved exactly as written.');
  String mathCantShowEnv(Object name) => _f('Openote can’t show “{name}” yet. The maths is saved exactly as written.', {'name': name});
  String get mathCantWorkOut => _t('Couldn’t work that out.');
  String get mathCantWorkOutYet => _t('This uses something Openote can’t work out yet.');
  String get mathCatBuild => _t('Structures');
  String get mathCatCommon => _t('Common');
  String get mathCatGeometry => _t('Geometry');
  String get mathCatScience => _t('Science');
  String get mathCatSets => _t('Sets and logic');
  String get mathCatStats => _t('Statistics');
  String get mathDegrees => _t('Degrees. Click for radians.');
  String get mathDegreesName => _t('Degrees');
  String get mathDoorCalculus => _t('Calculus');
  String get mathDoorCompare => _t('Compare');
  String get mathDoorFunctions => _t('Functions');
  String get mathDoorGreek => _t('Greek');
  String get mathDoorOperators => _t('Operators');
  String get mathDoorSets => _t('Sets');
  String get mathDoorShapes => _t('Structures');
  String get mathDoorSubjects => _t('Subjects');
  String get mathEmpty => _t('Empty');
  String get mathEmptyEquation => _t('Empty equation. Click to edit.');
  String get mathEndsEarly => _t('It ends too soon.');
  String mathEnterValues(Object names) => _f('Enter {names}', {'names': names});
  String get mathEquationGone => _t('Its equation was deleted, so there’s nothing to work out.');
  String get mathEvaluate => _t('Evaluate');
  String get mathEvaluateTip => _t('Try values in this equation, beside it');
  String get mathFactorial => _t('A factorial needs a whole number, 0 or more.');
  String get mathFigures => _t('Figures');
  String get mathFind => _t('Find');
  String get mathFindSymbol => _t('Find a symbol by name');
  String get mathGraph => _t('Graph');
  String get mathGraphTip => _t('Graph this equation beside it');
  String get mathLatex => _t('LaTeX');
  String get mathLatexHint => _t('LaTeX or plain maths, such as \\sum_(n=1)^oo 1/n^2');
  String get mathLogBase => _t('A log needs a base above 1.');
  String mathMissing(Object mark) => _f('Missing {mark}.', {'mark': mark});
  String mathNeedsBrackets(Object name) => _f('{name} needs brackets, such as {name}(a, b).', {'name': name});
  String mathNeedsNumbers(Object name, Object count) => _f('{name} needs {count} numbers.', {'name': name, 'count': count});
  String mathNoButton(Object more, Object writeLatex) => _f('No button for that yet. You can write anything from {more} ▸ {writeLatex}.', {'more': more, 'writeLatex': writeLatex});
  String get mathNoValue => _t('No value');
  String get mathNotInEquation => _t('Not in this equation');
  String get mathNothingToGraph => _t('Nothing to graph yet.');
  String get mathNothingToWorkOut => _t('Nothing to work out yet.');
  String get mathOneEquals => _t('Use only one equals sign.');
  String get mathOneLetterLeft => _t('Put one letter on its own on the left, then try values.');
  String get mathOneSide => _t('Use one side of the equals sign only.');
  String get mathPasteUnreadable => _t('Couldn’t read that maths, so nothing changed. It’s still on your clipboard.');
  String get mathRadians => _t('Radians. Click for degrees.');
  String get mathRadiansName => _t('Radians');
  String get mathResetView => _t('Reset the view');
  String mathSearchFirst(Object enter) => _f('{enter} picks the first match', {'enter': enter});
  String get mathSearchHint => _t('Search, such as “not equal” or “theta”');
  String get mathStartWithY => _t('Start it with y = to graph it.');
  static const _mathSymbolName = <String, String>{
    'frac': 'fraction',
    'power': 'power',
    'subscript': 'subscript',
    'subsup': 'power and subscript',
    'sqrt': 'square root',
    'nthroot': 'nth root',
    'cbrt': 'cube root',
    'sum': 'sum',
    'int': 'integral',
    'iint': 'double integral',
    'oint': 'closed integral',
    'prod': 'product',
    'sumin': 'sum from i = 1 to n',
    'suminf': 'sum to infinity',
    'prodin': 'product from i = 1 to n',
    'intdx': 'definite integral, with dx',
    'limx0': 'limit as x goes to 0',
    'limxinf': 'limit as x goes to infinity',
    'lim': 'limit',
    'ddx': 'derivative',
    'partial': 'partial derivative',
    'paren': 'brackets that fit',
    'abs': 'absolute value',
    'floor': 'floor',
    'ceil': 'ceiling',
    'cases': 'piecewise',
    'matrix': 'matrix',
    'determinant': 'determinant',
    'binom': 'choose',
    'bar': 'bar',
    'hat': 'hat',
    'vec': 'vector arrow',
    'dot': 'dot',
    'tilde': 'tilde',
    'prime': 'prime',
    'words': 'words',
    'pm': 'plus or minus',
    'times': 'times',
    'div': 'divide',
    'cdot': 'times',
    'neq': 'not equal',
    'approx': 'roughly equal',
    'leq': 'less than or equal',
    'geq': 'greater than or equal',
    'lt': 'less than',
    'gt': 'greater than',
    'percent': 'percent',
    'degree': 'degrees',
    'infty': 'infinity',
    'factorial': 'factorial',
    'propto': 'proportional to',
    'ldots': 'and so on',
    'equiv': 'identical to',
    'eq': 'equals',
    'cong': 'congruent to',
    'll': 'much less than',
    'gg': 'much greater than',
    'to': 'goes to',
    'gets': 'left arrow',
    'leftrightarrow': 'both ways',
    'implies': 'implies',
    'impliedby': 'is implied by',
    'iff': 'if and only if',
    'mapsto': 'maps to',
    'therefore': 'therefore',
    'because': 'because',
    'in': 'is in',
    'notin': 'is not in',
    'subset': 'subset of',
    'subseteq': 'subset of or equal',
    'notsubset': 'not a subset of',
    'cup': 'union',
    'cap': 'intersection',
    'emptyset': 'empty set',
    'setminus': 'without',
    'naturals': 'natural numbers',
    'integers': 'integers',
    'rationals': 'rational numbers',
    'reals': 'real numbers',
    'complex': 'complex numbers',
    'forall': 'for all',
    'exists': 'there exists',
    'lnot': 'not',
    'land': 'and',
    'lor': 'or',
    'oplus': 'exclusive or',
    'mid': 'divides',
    'nmid': 'does not divide',
    'xbar': 'sample mean',
    'xhat': 'estimate',
    'sim': 'is distributed as',
    'mu': 'mean',
    'sigma_sym': 'standard deviation',
    'variance': 'variance',
    'prob': 'probability',
    'expect': 'expected value',
    'given': 'given',
    'angle': 'angle',
    'triangle': 'triangle',
    'parallel': 'parallel to',
    'perp': 'perpendicular to',
    'similar': 'similar to',
    'congruent': 'congruent to',
    'rlharp': 'reversible reaction',
    'Delta_sci': 'change in',
    'rho': 'density',
    'lambda_sci': 'wavelength',
    'hbar': 'reduced Planck constant',
    'nabla': 'gradient',
    'fn_arcsin': 'sin inverse',
    'fn_arccos': 'cos inverse',
    'fn_arctan': 'tan inverse',
    'fn_gcd': 'greatest common divisor',
    'fn_lcm': 'lowest common multiple',
    'fn_max': 'larger of',
    'fn_min': 'smaller of',
    'fn_nCr': 'combinations',
    'fn_nPr': 'permutations',
    'fn_logbase': 'log to a base',
    'fn_etox': 'e to the power',
    'fn_mod': 'remainder',
    'fn_dx': 'with respect to x',
    'nless': 'not less than',
    'ngtr': 'not greater than',
    'nleq': 'not less than or equal',
    'ngeq': 'not greater than or equal',
    'nsim': 'not similar to',
    'ncong': 'not congruent to',
    'nequiv': 'not identical to',
    'nparallel': 'not parallel to',
    'nsubseteq': 'not a subset of or equal',
    'nsupset': 'does not contain',
    'nsupseteq': 'does not contain or equal',
    'nexists': 'there is no',
    'nrightarrow': 'does not go to',
    'nimplies': 'does not imply',
    'niff': 'not equivalent to',
    'mp': 'minus or plus',
    'ast': 'star operator',
    'circ': 'composed with',
    'bullet': 'bullet',
    'otimes': 'tensor product',
    'odot': 'circled dot',
    'surd': 'root sign',
    'partial_sym': 'partial',
    'vdots': 'vertical dots',
    'cdots': 'middle dots',
    'ddots': 'diagonal dots',
    'simeq': 'asymptotically equal',
    'doteq': 'approaches the limit',
    'models': 'models',
    'vdash': 'proves',
    'supset': 'contains',
    'supseteq': 'contains or equals',
    'subsetneq': 'strictly a subset of',
    'ni': 'contains the element',
    'varnothing': 'the empty set',
    'aleph': 'aleph',
    'primes': 'prime numbers',
    'uparrow': 'up arrow',
    'downarrow': 'down arrow',
    'longrightarrow': 'long arrow',
    'hookrightarrow': 'injects into',
    'nearrow': 'increasing',
    'searrow': 'decreasing',
    'measuredangle': 'measured angle',
    'square_shape': 'square',
    'diamond': 'diamond',
    'rightangle': 'right angle',
    'propto_sci': 'proportional to',
    'ell': 'length',
    'Re': 'real part',
    'Im': 'imaginary part',
    'mho': 'sample space',
    'binomial': 'binomial distribution',
    'normal': 'normal distribution',
  };
  String mathSymbolName(Object id) => _t(_mathSymbolName['$id'] ?? '');
  String get mathTipCalculus => _t('Derivatives, integrals, limits, sums and products');
  String get mathTipCompare => _t('Equals, inequalities and arrows');
  String get mathTipFunctions => _t('sin, cos, log and more');
  String get mathTipGreek => _t('Every Greek letter');
  String get mathTipOperators => _t('Plus or minus, times, divide and more');
  String get mathTipSets => _t('Membership, subsets, number sets and logic');
  String get mathTipShapes => _t('Indices, roots, brackets, matrices and accents');
  String get mathTipSubjects => _t('Geometry, statistics and science');
  String mathTips(Object space) => _f('1/2 makes a fraction · \\sqrt \\sum \\theta · = then {space} works it out · Tab goes to the next box', {'space': space});
  String get mathTooDeep => _t('Too many brackets inside each other.');
  String mathUnexpected(Object text) => _f('Openote didn’t expect “{text}” here.', {'text': text});
  String mathUnknownCommand(Object command) => _f('Openote doesn’t know {command} yet. The maths is saved exactly as written.', {'command': command});
  String mathUnknownName(Object name) => _f('Openote doesn’t know “{name}”.', {'name': name});
  String get mathVerticalNeedsNumber => _t('A vertical line needs a number, such as x = 3.');
  String get mathVerticalNoValue => _t('A vertical line has no value to work out.');
  String get mathWorkAgain => _t('Work it out again');
  String get mathWriteLatex => _t('Write LaTeX');
  String get mathWritingLatex => _t('Writing LaTeX. Anything the buttons can’t do goes here.');
  String get mathXBothSides => _t('x is on both sides, so it can’t be graphed.');
  String get menuDelete => _t('Delete');
  String get navRecent => _t('Recent');
  String mathSemanticLabel(Object latex) => _f('Equation: {latex}', {'latex': latex});
}

/// `a, b and c` in [l]'s language.
String listIn(L l, List<String> parts) {
  if (parts.length < 2) return parts.join();
  return l.listAnd(parts.take(parts.length - 1).join(l.listSep), parts.last);
}
