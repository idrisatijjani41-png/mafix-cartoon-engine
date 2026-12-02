import 'package:flutter/material.dart';

class CharacterReferenceCard extends StatelessWidget {
  const CharacterReferenceCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'PERMANENT CHARACTER REFERENCES',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: Colors.deepPurple,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'These reference designs are saved for Smart Boy & The Teacher.',
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _CharacterReference(
                    image: 'assets/characters/smart_boy_reference.png',
                    name: 'Smart Boy',
                    description: 'Yellow hoodie • Glasses',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _CharacterReference(
                    image: 'assets/characters/teacher_reference.png',
                    name: 'The Teacher',
                    description: 'Navy blazer • Blue tie',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Reference images help keep the character designs consistent. '
              'They do not guarantee perfectly identical results in every generated scene.',
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }
}

class _CharacterReference extends StatelessWidget {
  final String image;
  final String name;
  final String description;

  const _CharacterReference({
    required this.image,
    required this.name,
    required this.description,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 3 / 4,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.asset(
              image,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) {
                return Container(
                  color: Colors.deepPurple.shade50,
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.image_not_supported_outlined,
                    size: 36,
                    color: Colors.deepPurple,
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          name,
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        Text(
          description,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 11, color: Colors.black54),
        ),
      ],
    );
  }
}
