// What the four study modes look like in lists and buttons (Vokora's `modes`).
import 'package:flutter/material.dart';

import '../learning.dart';

const studyModeIcons = <StudyMode, IconData>{
  StudyMode.cards: Icons.style_outlined,
  StudyMode.write: Icons.edit_outlined,
  StudyMode.choice: Icons.checklist,
  StudyMode.test: Icons.quiz_outlined,
};

/// English UI text (key in `german`).
const studyModeLabels = <StudyMode, String>{
  StudyMode.cards: 'Flashcards',
  StudyMode.write: 'Writing',
  StudyMode.choice: 'Multiple choice',
  StudyMode.test: 'Vocabulary test',
};
