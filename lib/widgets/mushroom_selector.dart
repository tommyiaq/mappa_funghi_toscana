import 'package:flutter/material.dart';
import '../constants/app_constants.dart';

class MushroomSelector extends StatelessWidget {
  final List<String> mushroomTypes;
  final List<bool> selectedMushrooms;
  final Function(List<bool>) onSelectionChanged;

  const MushroomSelector({
    super.key,
    required this.mushroomTypes,
    required this.selectedMushrooms,
    required this.onSelectionChanged,
  });

  @override
  Widget build(BuildContext context) {
    final scelte = [
      for (int i = 0; i < mushroomTypes.length; i++)
        if (i < selectedMushrooms.length && selectedMushrooms[i])
          mushroomTypes[i],
    ];
    // Prima che le specie arrivino non c'e' nulla da scegliere: dire
    // 'Nessuno' farebbe credere a una scelta che l'utente non ha fatto.
    final riassunto = mushroomTypes.isEmpty
        ? ''
        : scelte.isEmpty
            ? 'Nessuno'
            : scelte.length == mushroomTypes.length
                ? 'Tutti'
                : scelte.join(', ');

    return GestureDetector(
      onTap: () async {
        final List<bool> tempSelection = List.from(selectedMushrooms);
        final result = await showDialog<List<bool>>(
          context: context,
          builder: (context) {
            return StatefulBuilder(
              builder: (context, setState) {
                return AlertDialog(
                  title: const Text('Seleziona tipi di fungo'),
                  // Scorrevole: su uno schermo basso le specie non ci stanno
                  // tutte, e una Column fissa sfonderebbe il dialogo.
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (int i = 0; i < mushroomTypes.length; i++)
                          CheckboxListTile(
                            value: tempSelection[i],
                            onChanged: (val) {
                              setState(() {
                                tempSelection[i] = val!;
                              });
                            },
                            title: Text(mushroomTypes[i]),
                            controlAffinity: ListTileControlAffinity.leading,
                          ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, null),
                      child: const Text('Annulla'),
                    ),
                    ElevatedButton(
                      onPressed: () => Navigator.pop(context, tempSelection),
                      child: const Text('Applica'),
                    ),
                  ],
                );
              },
            );
          },
        );
        
        if (result != null && result != selectedMushrooms) {
          onSelectionChanged(result);
        }
      },
      child: InputDecorator(
        decoration: const InputDecoration(
          labelText: 'Tipi di fungo',
          border: OutlineInputBorder(),
          contentPadding: AppConstants.controlPadding,
        ),
        child: Row(
          children: [
            Icon(Icons.check_circle,
                color: scelte.isEmpty ? Colors.grey : Colors.green,
                size: AppConstants.iconSize),
            const SizedBox(width: AppConstants.spacingSmall),
            // Una riga sola che si accorcia: elencare icona e nome di ogni
            // specie sfondava il riquadro appena passavano di due, e un Row
            // non taglia -- disegnava sopra l'intestazione.
            Expanded(
              child: Text(riassunto,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
    );
  }
}
