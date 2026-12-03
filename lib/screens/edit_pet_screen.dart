import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:ficha_pet/providers/pet_provider.dart';
import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/services/media_storage_service.dart';
import 'package:ficha_pet/utils/date_utils.dart' as date_utils;
import 'package:ficha_pet/utils/pet_labels.dart';
import 'package:ficha_pet/widgets/base64_image.dart';

class EditPetScreen extends StatefulWidget {
  /// `null` para crear una mascota nueva.
  final int? petId;

  const EditPetScreen({super.key, this.petId});

  @override
  State<EditPetScreen> createState() => _EditPetScreenState();
}

class _EditPetScreenState extends State<EditPetScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _birthdayController = TextEditingController();
  final _weightController = TextEditingController();
  final _breedController = TextEditingController();
  final _vaccineTypeController = TextEditingController();
  final _lastVaccineDateController = TextEditingController();
  final _nextVaccineDateController = TextEditingController();
  final _dewormingProductController = TextEditingController();
  final _lastDewormingDateController = TextEditingController();
  final _nextDewormingDateController = TextEditingController();
  final _emergencyNameController = TextEditingController();
  final _emergencyPhoneController = TextEditingController();
  final _emergencyAddressController = TextEditingController();

  String _selectedType = '';
  String _selectedGender = '';
  String _selectedChip = '';
  String _petImageBase64 = '';
  String _petImageLocalPath = '';
  String _vaccineCardBase64 = '';
  String _vaccineCardLocalPath = '';
  bool _isSaving = false;

  bool _noBirthday = false;
  bool _noWeight = false;
  bool _noBreed = false;
  bool _noVaccine = false;
  bool _noDeworming = false;
  bool _noEmergency = false;

  Pet? _currentPet;

  bool get _isEditing => widget.petId != null;

  bool get _isLinkedVetEdit {
    final pet = _currentPet;
    if (!_isEditing || pet == null) return false;
    final provider = Provider.of<PetProvider>(context, listen: false);
    return provider.isActiveUserVet && pet.ownerId != provider.activeUserId;
  }

  @override
  void initState() {
    super.initState();
    if (_isEditing) _loadPetData();
  }

  void _loadPetData() {
    final provider = Provider.of<PetProvider>(context, listen: false);
    final pet = provider.getPetById(widget.petId);
    if (pet == null) return;
    _currentPet = pet;
    _nameController.text = pet.name;
    _birthdayController.text = pet.birthday;
    _weightController.text = pet.weight;
    _breedController.text = pet.breed;
    _vaccineTypeController.text = pet.vaccineType;
    _lastVaccineDateController.text = pet.lastVaccineDate;
    _nextVaccineDateController.text = pet.nextVaccineDate;
    _dewormingProductController.text = pet.dewormingProduct;
    _lastDewormingDateController.text = pet.lastDewormingDate;
    _nextDewormingDateController.text = pet.nextDewormingDate;
    _selectedType = pet.type;
    _selectedGender = pet.gender;
    _selectedChip = pet.chip;
    _petImageBase64 = pet.files.petImage;
    _petImageLocalPath = pet.files.petImageLocalPath;
    _vaccineCardBase64 = pet.files.vaccineCard;
    _vaccineCardLocalPath = pet.files.vaccineCardLocalPath;
    _emergencyNameController.text = pet.emergencyContact.name;
    _emergencyPhoneController.text = pet.emergencyContact.phone;
    _emergencyAddressController.text = pet.emergencyContact.address;

    _noBirthday = pet.birthday.trim().isEmpty;
    _noWeight = pet.weight.trim().isEmpty;
    _noBreed = pet.breed.trim().isEmpty;
    _noVaccine = pet.lastVaccineDate.trim().isEmpty &&
        pet.nextVaccineDate.trim().isEmpty &&
        pet.vaccineType.trim().isEmpty;
    _noDeworming = pet.lastDewormingDate.trim().isEmpty &&
        pet.nextDewormingDate.trim().isEmpty &&
        pet.dewormingProduct.trim().isEmpty;
    _noEmergency = pet.emergencyContact.name.trim().isEmpty &&
        pet.emergencyContact.phone.trim().isEmpty &&
        pet.emergencyContact.address.trim().isEmpty;
  }

  /// Propone la próxima fecha sumando [days] a la última.
  void _suggestNextDate(
      TextEditingController last, TextEditingController next, int days) {
    final lastDate = DateTime.tryParse(last.text);
    if (lastDate == null) return;
    next.text =
        date_utils.formatDateForInput(lastDate.add(Duration(days: days)));
  }

  Future<void> _pickDate(
    TextEditingController controller, {
    required DateTime firstDate,
    required DateTime lastDate,
    VoidCallback? onPicked,
  }) async {
    final current = DateTime.tryParse(controller.text);
    var initial = current ?? DateTime.now();
    if (initial.isBefore(firstDate)) initial = firstDate;
    if (initial.isAfter(lastDate)) initial = lastDate;

    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (date != null) {
      setState(() {
        controller.text = date_utils.formatDateForInput(date);
        onPicked?.call();
      });
    }
  }

  Future<void> _pickImage(ImageSource source, {required bool isPetImage}) async {
    try {
      final picker = ImagePicker();
      final image = await picker.pickImage(
        source: source,
        maxWidth: isPetImage ? 1000 : 1400,
        maxHeight: isPetImage ? 1000 : 1400,
        imageQuality: 85,
      );
      if (image == null || !mounted) return;
      final bytes = await image.readAsBytes();
      if (!mounted) return;
      final provider = Provider.of<PetProvider>(context, listen: false);
      final userId = provider.activeUserId.isNotEmpty
          ? provider.activeUserId
          : 'default';
      final savedPath = await provider.mediaStorage.saveCompressedImage(
        userId: userId,
        bytes: bytes,
        kind: isPetImage ? MediaKind.avatar : MediaKind.document,
      );
      if (!mounted) return;
      setState(() {
        if (isPetImage) {
          _petImageLocalPath = savedPath;
          _petImageBase64 = '';
        } else {
          _vaccineCardLocalPath = savedPath;
          _vaccineCardBase64 = '';
        }
      });
    } catch (e) {
      _showSnackBar('Error al seleccionar imagen: $e');
    }
  }

  Future<void> _savePet() async {
    if (!_formKey.currentState!.validate()) {
      _showSnackBar('Revisa los campos marcados en rojo');
      return;
    }
    if (_selectedType.isEmpty) {
      _showSnackBar('Por favor selecciona el tipo de mascota');
      return;
    }
    if (_selectedGender.isEmpty) {
      _showSnackBar('Por favor selecciona el sexo');
      return;
    }
    if (_selectedChip.isEmpty) {
      _showSnackBar('Por favor selecciona si tiene microchip');
      return;
    }

    setState(() => _isSaving = true);

    try {
      final provider = Provider.of<PetProvider>(context, listen: false);
      final pet = Pet(
        id: _currentPet?.id,
        ownerId: _currentPet?.ownerId ?? '',
        linkedVetIds: List.of(_currentPet?.linkedVetIds ?? []),
        shareCode: _currentPet?.shareCode,
        name: _nameController.text.trim(),
        type: _selectedType,
        birthday: _birthdayController.text,
        weight: _weightController.text.trim().replaceAll(',', '.'),
        gender: _selectedGender,
        breed: _breedController.text.trim(),
        chip: _selectedChip,
        lastVaccineDate: _lastVaccineDateController.text,
        nextVaccineDate: _nextVaccineDateController.text,
        vaccineType: _vaccineTypeController.text.trim(),
        lastDewormingDate: _lastDewormingDateController.text,
        nextDewormingDate: _nextDewormingDateController.text,
        dewormingProduct: _dewormingProductController.text.trim(),
        medicalHistory: List.of(_currentPet?.medicalHistory ?? []),
        weightHistory: List.of(_currentPet?.weightHistory ?? []),
        files: PetFiles(
          petImage: _petImageBase64,
          petImageLocalPath: _petImageLocalPath,
          vaccineCard: _vaccineCardBase64,
          vaccineCardLocalPath: _vaccineCardLocalPath,
          exams: List.of(_currentPet?.files.exams ?? []),
        ),
        emergencyContact: EmergencyContact(
          name: _emergencyNameController.text.trim(),
          phone: _emergencyPhoneController.text.trim(),
          address: _emergencyAddressController.text.trim(),
        ),
        prescriptions: List.of(_currentPet?.prescriptions ?? const []),
        clinicalLocks: _currentPet?.clinicalLocks ?? const ClinicalLocks(),
        isPinned: _currentPet?.isPinned ?? false,
        pinnedNote: _currentPet?.pinnedNote ?? '',
        pinnedByVetCount: _currentPet?.pinnedByVetCount ?? 0,
        pinnedNotes: List.of(_currentPet?.pinnedNotes ?? const []),
        ownerUpdatedAt: _currentPet?.ownerUpdatedAt ?? '',
        clinicalUpdatedAt: _currentPet?.clinicalUpdatedAt ?? '',
        updatedAt: _currentPet?.updatedAt ?? '',
      );

      if (_isEditing && _currentPet != null) {
        await provider.updatePet(pet);
      } else {
        await provider.addPet(pet);
      }

      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(SnackBar(
        content: Text(_isEditing
            ? 'Mascota actualizada correctamente'
            : 'Mascota agregada correctamente'),
      ));
    } catch (e) {
      _showSnackBar('Error al guardar: $e');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  void dispose() {
    for (final c in [
      _nameController,
      _birthdayController,
      _weightController,
      _breedController,
      _vaccineTypeController,
      _lastVaccineDateController,
      _nextVaccineDateController,
      _dewormingProductController,
      _lastDewormingDateController,
      _nextDewormingDateController,
      _emergencyNameController,
      _emergencyPhoneController,
      _emergencyAddressController,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _buildVetLockBanner(String vetName) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.verified_user_rounded, size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              vetName.isNotEmpty
                  ? 'Certificado por veterinario ($vetName) · Solo lectura'
                  : 'Certificado por veterinario · Solo lectura',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.onPrimaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final isVetAccount =
        Provider.of<PetProvider>(context, listen: false).isActiveUserVet;
    final locks = _currentPet?.clinicalLocks ?? const ClinicalLocks();
    final vaccineLocked = _isEditing && !isVetAccount && locks.vaccineByVet;
    final dewormingLocked =
        _isEditing && !isVetAccount && locks.dewormingByVet;
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Editar Mascota' : 'Nueva Mascota'),
      ),
      body: AbsorbPointer(
        absorbing: _isSaving,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildSectionTitle('Perfil'),
                    const SizedBox(height: 16),
                    Center(child: _buildProfileImage()),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _nameController,
                      enabled: !_isLinkedVetEdit,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Nombre de la mascota *',
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Por favor ingresa un nombre';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 24),

                    _buildSectionTitle('Información Básica'),
                    const SizedBox(height: 16),
                    _buildSelector(
                      title: 'Tipo *',
                      selected: _selectedType,
                      enabled: !_isLinkedVetEdit,
                      options: [
                        ('dog', 'Perro', petTypeIcon('dog')),
                        ('cat', 'Gato', petTypeIcon('cat')),
                      ],
                      onChanged: (v) => setState(() => _selectedType = v),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildDateField(
                                controller: _birthdayController,
                                label: 'Nacimiento *',
                                enabled: !_isLinkedVetEdit && !_noBirthday,
                                onTap: () => _pickDate(
                                  _birthdayController,
                                  firstDate: DateTime(1990),
                                  lastDate: now,
                                ),
                                validator: (value) {
                                  if (_isLinkedVetEdit || _noBirthday) {
                                    return null;
                                  }
                                  if (value == null || value.trim().isEmpty) {
                                    return 'Obligatorio o marca "No la tengo"';
                                  }
                                  return null;
                                },
                              ),
                              if (!_isLinkedVetEdit)
                                _buildSkipCheckbox(
                                  key: const ValueKey('skip_birthday'),
                                  label: 'No la tengo',
                                  value: _noBirthday,
                                  onChanged: (v) => setState(() {
                                    _noBirthday = v;
                                    if (v) _birthdayController.clear();
                                  }),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TextFormField(
                                controller: _weightController,
                                enabled: !_noWeight,
                                decoration: const InputDecoration(
                                  labelText: 'Peso (kg) *',
                                  suffixText: 'kg',
                                ),
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                inputFormatters: [
                                  FilteringTextInputFormatter.allow(
                                      RegExp(r'[0-9.,]')),
                                ],
                                validator: (value) {
                                  if (_noWeight) return null;
                                  if (value == null || value.trim().isEmpty) {
                                    return 'Obligatorio o marca "No la tengo"';
                                  }
                                  final w = double.tryParse(
                                      value.trim().replaceAll(',', '.'));
                                  if (w == null || w <= 0 || w > 200) {
                                    return 'Peso no válido';
                                  }
                                  return null;
                                },
                              ),
                              _buildSkipCheckbox(
                                key: const ValueKey('skip_weight'),
                                label: 'No la tengo',
                                value: _noWeight,
                                onChanged: (v) => setState(() {
                                  _noWeight = v;
                                  if (v) _weightController.clear();
                                }),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _buildSelector(
                      title: 'Sexo *',
                      selected: _selectedGender,
                      enabled: !_isLinkedVetEdit,
                      options: const [
                        ('male', 'Macho', Icons.male),
                        ('female', 'Hembra', Icons.female),
                      ],
                      onChanged: (v) => setState(() => _selectedGender = v),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _breedController,
                      enabled: !_isLinkedVetEdit && !_noBreed,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'Raza *'),
                      validator: (value) {
                        if (_isLinkedVetEdit || _noBreed) return null;
                        if (value == null || value.trim().isEmpty) {
                          return 'Ingresa la raza o marca "No la tengo"';
                        }
                        return null;
                      },
                    ),
                    if (!_isLinkedVetEdit)
                      _buildSkipCheckbox(
                        key: const ValueKey('skip_breed'),
                        label: 'No la tengo',
                        value: _noBreed,
                        onChanged: (v) => setState(() {
                          _noBreed = v;
                          if (v) _breedController.clear();
                        }),
                      ),
                    const SizedBox(height: 16),
                    _buildSelector(
                      title: 'Microchip *',
                      selected: _selectedChip,
                      enabled: !_isLinkedVetEdit,
                      options: const [
                        ('yes', 'Sí', Icons.check),
                        ('no', 'No', Icons.close),
                      ],
                      onChanged: (v) => setState(() => _selectedChip = v),
                    ),
                    const SizedBox(height: 24),

                    _buildSectionTitle('Vacunación'),
                    if (vaccineLocked)
                      _buildVetLockBanner(locks.vaccineVetName)
                    else ...[
                      _buildSkipCheckbox(
                        key: const ValueKey('skip_vaccine'),
                        label: 'No la tengo (recién nacido o extraviada)',
                        value: _noVaccine,
                        onChanged: (v) => setState(() {
                          _noVaccine = v;
                          if (v) {
                            _lastVaccineDateController.clear();
                            _nextVaccineDateController.clear();
                            _vaccineTypeController.clear();
                            _vaccineCardBase64 = '';
                            _vaccineCardLocalPath = '';
                          }
                        }),
                      ),
                      const SizedBox(height: 8),
                    ],
                    _buildDateField(
                      controller: _lastVaccineDateController,
                      label: 'Fecha de última vacuna *',
                      enabled: !vaccineLocked && !_noVaccine,
                      onTap: () => _pickDate(
                        _lastVaccineDateController,
                        firstDate: DateTime(2000),
                        lastDate: now,
                        onPicked: () => _suggestNextDate(
                            _lastVaccineDateController,
                            _nextVaccineDateController,
                            365),
                      ),
                      validator: (value) {
                        if (vaccineLocked || _noVaccine) return null;
                        if (value == null || value.trim().isEmpty) {
                          return 'Obligatorio o marca "No la tengo"';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    _buildDateField(
                      controller: _nextVaccineDateController,
                      label: 'Fecha de próxima vacuna *',
                      helper: 'Se propone 1 año después; puedes cambiarla',
                      enabled: !vaccineLocked && !_noVaccine,
                      onTap: () => _pickDate(
                        _nextVaccineDateController,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(now.year + 5),
                      ),
                      validator: (value) {
                        if (vaccineLocked || _noVaccine) return null;
                        if (value == null || value.trim().isEmpty) {
                          return 'Obligatorio o marca "No la tengo"';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _vaccineTypeController,
                      enabled: !vaccineLocked && !_noVaccine,
                      decoration:
                          const InputDecoration(labelText: 'Tipo de vacuna *'),
                      validator: (value) {
                        if (vaccineLocked || _noVaccine) return null;
                        if (value == null || value.trim().isEmpty) {
                          return 'Ingresa el tipo de vacuna o marca "No la tengo"';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    const Text('Carnet de vacunación',
                        style: TextStyle(fontWeight: FontWeight.w500)),
                    const SizedBox(height: 8),
                    _buildVaccineCard(enabled: !vaccineLocked && !_noVaccine),
                    const SizedBox(height: 24),

                    _buildSectionTitle('Desparasitación'),
                    if (dewormingLocked)
                      _buildVetLockBanner(locks.dewormingVetName)
                    else ...[
                      _buildSkipCheckbox(
                        key: const ValueKey('skip_deworming'),
                        label: 'No la tengo (recién nacido o extraviada)',
                        value: _noDeworming,
                        onChanged: (v) => setState(() {
                          _noDeworming = v;
                          if (v) {
                            _lastDewormingDateController.clear();
                            _nextDewormingDateController.clear();
                            _dewormingProductController.clear();
                          }
                        }),
                      ),
                      const SizedBox(height: 8),
                    ],
                    _buildDateField(
                      controller: _lastDewormingDateController,
                      label: 'Fecha de última desparasitación *',
                      enabled: !dewormingLocked && !_noDeworming,
                      onTap: () => _pickDate(
                        _lastDewormingDateController,
                        firstDate: DateTime(2000),
                        lastDate: now,
                        onPicked: () => _suggestNextDate(
                            _lastDewormingDateController,
                            _nextDewormingDateController,
                            180),
                      ),
                      validator: (value) {
                        if (dewormingLocked || _noDeworming) return null;
                        if (value == null || value.trim().isEmpty) {
                          return 'Obligatorio o marca "No la tengo"';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    _buildDateField(
                      controller: _nextDewormingDateController,
                      label: 'Fecha de próxima desparasitación *',
                      helper: 'Se propone 6 meses después; puedes cambiarla',
                      enabled: !dewormingLocked && !_noDeworming,
                      onTap: () => _pickDate(
                        _nextDewormingDateController,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(now.year + 5),
                      ),
                      validator: (value) {
                        if (dewormingLocked || _noDeworming) return null;
                        if (value == null || value.trim().isEmpty) {
                          return 'Obligatorio o marca "No la tengo"';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _dewormingProductController,
                      enabled: !dewormingLocked && !_noDeworming,
                      decoration: const InputDecoration(
                          labelText: 'Producto de desparasitación *'),
                      validator: (value) {
                        if (dewormingLocked || _noDeworming) return null;
                        if (value == null || value.trim().isEmpty) {
                          return 'Ingresa el producto o marca "No la tengo"';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 24),

                    _buildSectionTitle('Contacto de Emergencia'),
                    if (!_isLinkedVetEdit)
                      _buildSkipCheckbox(
                        key: const ValueKey('skip_emergency'),
                        label: 'No la tengo',
                        value: _noEmergency,
                        onChanged: (v) => setState(() {
                          _noEmergency = v;
                          if (v) {
                            _emergencyNameController.clear();
                            _emergencyPhoneController.clear();
                            _emergencyAddressController.clear();
                          }
                        }),
                      ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _emergencyNameController,
                      enabled: !_isLinkedVetEdit && !_noEmergency,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'Nombre *'),
                      validator: (value) {
                        if (_isLinkedVetEdit || _noEmergency) return null;
                        if (value == null || value.trim().isEmpty) {
                          return 'Ingresa el nombre o marca "No la tengo"';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _emergencyPhoneController,
                      enabled: !_isLinkedVetEdit && !_noEmergency,
                      decoration:
                          const InputDecoration(labelText: 'Teléfono *'),
                      keyboardType: TextInputType.phone,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                            RegExp(r'[0-9+\-\s()]')),
                      ],
                      validator: (value) {
                        if (_isLinkedVetEdit || _noEmergency) return null;
                        if (value == null || value.trim().isEmpty) {
                          return 'Ingresa el teléfono o marca "No la tengo"';
                        }
                        final digits = value.replaceAll(RegExp(r'\D'), '');
                        if (digits.length < 7) return 'Teléfono no válido';
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _emergencyAddressController,
                      enabled: !_isLinkedVetEdit && !_noEmergency,
                      decoration:
                          const InputDecoration(labelText: 'Dirección *'),
                      maxLines: 2,
                      validator: (value) {
                        if (_isLinkedVetEdit || _noEmergency) return null;
                        if (value == null || value.trim().isEmpty) {
                          return 'Ingresa la dirección o marca "No la tengo"';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 32),

                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _isSaving ? null : _savePet,
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        icon: _isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.save),
                        label: Text(_isSaving ? 'Guardando...' : 'Guardar'),
                      ),
                    ),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProfileImage() {
    final scheme = Theme.of(context).colorScheme;
    final hasImage =
        _petImageBase64.isNotEmpty || _petImageLocalPath.isNotEmpty;
    return Stack(
      children: [
        GestureDetector(
          onTap: _isLinkedVetEdit
              ? null
              : () => _showImagePickerDialog(isPetImage: true),
          child: Container(
            width: 120,
            height: 120,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: scheme.surfaceContainerHighest,
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: ClipOval(
              child: Base64Image(
                source: _petImageBase64,
                localPath: _petImageLocalPath,
                placeholder: Icon(
                  Icons.camera_alt_rounded,
                  size: 46,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
        if (hasImage && !_isLinkedVetEdit)
          Positioned(
            right: 0,
            top: 0,
            child: _removeButton(() => setState(() {
                  _petImageBase64 = '';
                  _petImageLocalPath = '';
                })),
          ),
      ],
    );
  }

  Widget _buildVaccineCard({bool enabled = true}) {
    final scheme = Theme.of(context).colorScheme;
    final hasImage =
        _vaccineCardBase64.isNotEmpty || _vaccineCardLocalPath.isNotEmpty;
    return Stack(
      children: [
        GestureDetector(
          onTap: enabled ? () => _showImagePickerDialog(isPetImage: false) : null,
          child: Container(
            height: 160,
            width: double.infinity,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Base64Image(
                source: _vaccineCardBase64,
                localPath: _vaccineCardLocalPath,
                fit: BoxFit.contain,
                placeholder: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_photo_alternate_rounded,
                          size: 44, color: scheme.onSurfaceVariant),
                      const SizedBox(height: 6),
                      Text(
                        enabled
                            ? 'Toca para agregar una foto'
                            : 'Carnet bloqueado por certificación veterinaria',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (hasImage && enabled)
          Positioned(
            right: 6,
            top: 6,
            child: _removeButton(() => setState(() {
                  _vaccineCardBase64 = '';
                  _vaccineCardLocalPath = '';
                })),
          ),
      ],
    );
  }

  Widget _removeButton(VoidCallback onPressed) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.errorContainer,
      shape: const CircleBorder(),
      elevation: 2,
      child: IconButton(
        tooltip: 'Quitar imagen',
        visualDensity: VisualDensity.compact,
        icon: Icon(Icons.close_rounded, size: 18, color: scheme.onErrorContainer),
        onPressed: onPressed,
      ),
    );
  }

  Widget _buildSkipCheckbox({
    Key? key,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return CheckboxListTile(
      key: key,
      value: value,
      onChanged: (v) => onChanged(v ?? false),
      title: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w500,
        ),
      ),
      controlAffinity: ListTileControlAffinity.leading,
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: EdgeInsets.zero,
    );
  }

  Widget _buildDateField({
    required TextEditingController controller,
    required String label,
    required VoidCallback onTap,
    String? helper,
    bool enabled = true,
    FormFieldValidator<String>? validator,
  }) {
    return TextFormField(
      controller: controller,
      readOnly: true,
      enabled: enabled,
      onTap: enabled ? onTap : null,
      validator: validator,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        prefixIcon: const Icon(Icons.event_rounded),
        suffixIcon: (!enabled || controller.text.isEmpty)
            ? null
            : IconButton(
                tooltip: 'Borrar fecha',
                icon: const Icon(Icons.clear_rounded),
                onPressed: () => setState(() => controller.clear()),
              ),
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    final scheme = Theme.of(context).colorScheme;
    return Text(
      title,
      style: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w800,
        color: scheme.onSurface,
      ),
    );
  }

  Widget _buildSelector({
    required String title,
    required String selected,
    required List<(String, String, IconData)> options,
    required ValueChanged<String> onChanged,
    bool enabled = true,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      ignoring: !enabled,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.6,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (var i = 0; i < options.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: _buildSelectionButton(
                      label: options[i].$2,
                      icon: options[i].$3,
                      isSelected: options[i].$1 == selected,
                      onTap: () => onChanged(options[i].$1),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectionButton({
    required String label,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border.all(
            color: isSelected ? scheme.primary : scheme.outlineVariant,
            width: isSelected ? 2 : 1,
          ),
          borderRadius: BorderRadius.circular(14),
          color: isSelected
              ? scheme.primaryContainer
              : scheme.surfaceContainerLow,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              color: isSelected
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                color: isSelected
                    ? scheme.onPrimaryContainer
                    : scheme.onSurface,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showImagePickerDialog({required bool isPetImage}) {
    showModalBottomSheet(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: const Text('Cámara'),
              onTap: () {
                Navigator.pop(sheetContext);
                _pickImage(ImageSource.camera, isPetImage: isPetImage);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Galería'),
              onTap: () {
                Navigator.pop(sheetContext);
                _pickImage(ImageSource.gallery, isPetImage: isPetImage);
              },
            ),
          ],
        ),
      ),
    );
  }
}
