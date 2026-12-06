import 'package:google_mlkit_image_labeling/google_mlkit_image_labeling.dart';

class GatekeeperResult {
  final bool isValidMangoCandidate;
  final String title;
  final String message;
  final String? detectedLabel;

  const GatekeeperResult({
    required this.isValidMangoCandidate,
    required this.title,
    required this.message,
    this.detectedLabel,
  });

  static const GatekeeperResult accepted = GatekeeperResult(
    isValidMangoCandidate: true,
    title: '',
    message: '',
  );
}

class MangoGatekeeperService {
  final ImageLabeler _labeler = ImageLabeler(
    options: ImageLabelerOptions(confidenceThreshold: 0.35),
  );

  static const Set<String> _strictFruitKeywords = {
    'mango',
    'fruit',
    'produce',
    'natural foods',
    'whole food',
    'local food',
    'superfood',
    'citrus',
    'peach',
    'pear',
    'apple',
    'lemon',
    'lime',
    'orange',
    'melon',
    'papaya',
    'avocado',
    'guava',
    'plum',
    'apricot',
    'nectarine',
    'vegetable',
    'gourd',
    'squash',
    'seedless fruit',
    'accessory fruit',
  };

  static const Set<String> _softOrganicKeywords = {
    'food',
    'ingredient',
    'plant',
    'tree',
    'leaf',
    'harvest',
    'crop',
    'agriculture',
    'organic',
  };

  static const Set<String> _humanKeywords = {
    'person',
    'human',
    'selfie',
    'face',
    'portrait',
    'smile',
    'beard',
    'hair',
    'eyebrow',
    'eyelash',
    'skin',
    'hand',
    'clothing',
    'shirt',
    'jacket',
    'glasses',
    'crowd',
    'moustache',
  };

  static const Set<String> _nonFruitRejectKeywords = {
    'vehicle',
    'car',
    'motorcycle',
    'bicycle',
    'bus',
    'truck',
    'airplane',
    'boat',
    'electronics',
    'computer',
    'laptop',
    'mobile phone',
    'phone',
    'screen',
    'monitor',
    'keyboard',
    'mouse',
    'document',
    'paper',
    'book',
    'text',
    'screenshot',
    'font',
    'handwriting',
    'furniture',
    'chair',
    'couch',
    'bed',
    'building',
    'architecture',
    'house',
    'room',
    'sky',
    'animal',
    'dog',
    'cat',
    'bird',
    'insect',
    'fish',
    'shoe',
    'footwear',
    'bag',
    'watch',
    'bottle',
    'cup',
    'mug',
    'toy',
    'wheel',
    'tire',
    'road',
    'money',
    'clock',
    'pizza',
    'burger',
    'sandwich',
    'bread',
    'cake',
    'pastry',
    'noodle',
    'pasta',
    'rice',
    'meat',
    'steak',
    'chicken',
    'seafood',
    'sushi',
    'coffee',
    'tea',
    'soup',
    'fast food',
    'dish',
    'meal',
    'tableware',
    'cutlery',
  };

  Future<GatekeeperResult> validateImage(String imagePath) async {
    try {
      final inputImage = InputImage.fromFilePath(imagePath);
      final labels = await _labeler.processImage(inputImage);

      if (labels.isEmpty) {
        return const GatekeeperResult(
          isValidMangoCandidate: false,
          title: 'আম শনাক্ত করা যায়নি',
          message: 'ছবিটি অস্পষ্ট বা এতে কোনো আম দেখা যাচ্ছে না। পরিষ্কার আলোয় আমের কাছ থেকে ছবি দিন।',
        );
      }

      bool hasStrictFruit = false;
      bool hasSoftOrganic = false;
      String? detectedHuman;
      String? detectedOther;

      for (final item in labels) {
        final name = item.label.trim().toLowerCase();
        final conf = item.confidence;

        if (_strictFruitKeywords.any((k) => name.contains(k)) && conf >= 0.38) {
          hasStrictFruit = true;
        }
        if (_softOrganicKeywords.any((k) => name.contains(k)) && conf >= 0.48) {
          hasSoftOrganic = true;
        }
        if (_humanKeywords.any((k) => name.contains(k)) && conf >= 0.50) {
          detectedHuman ??= item.label;
        }
        if (_nonFruitRejectKeywords.any((k) => name.contains(k)) && conf >= 0.50) {
          detectedOther ??= item.label;
        }
      }

      if (detectedHuman != null && !hasStrictFruit) {
        return GatekeeperResult(
          isValidMangoCandidate: false,
          title: 'আম ছাড়া অন্য ছবি শনাক্ত হয়েছে',
          message: 'এই ছবিতে মানুষ বা পোর্ট্রেট পাওয়া গেছে। সঠিক মান যাচাইয়ের জন্য অনুগ্রহ করে শুধু আমের ছবি দিন।',
          detectedLabel: detectedHuman,
        );
      }

      if (detectedOther != null && !hasStrictFruit) {
        return GatekeeperResult(
          isValidMangoCandidate: false,
          title: 'এটি আমের ছবি নয়',
          message: 'ছবিতে আমের পরিবর্তে ভিন্ন বস্তু ($detectedOther) শনাক্ত হয়েছে। অনুগ্রহ করে শুধু আমের স্পষ্ট ছবি আপলোড করুন।',
          detectedLabel: detectedOther,
        );
      }

      if (hasStrictFruit || hasSoftOrganic) {
        return GatekeeperResult.accepted;
      }

      final topLabel = labels.first.label;
      return GatekeeperResult(
        isValidMangoCandidate: false,
        title: 'আম শনাক্ত করা যায়নি',
        message: 'ছবিটি আমের সাথে মেলেনি (শনাক্ত: $topLabel)। অনুগ্রহ করে আমের কাছ থেকে পরিষ্কার ছবি তুলুন।',
        detectedLabel: topLabel,
      );
    } catch (_) {
      return GatekeeperResult.accepted;
    }
  }

  void dispose() {
    _labeler.close();
  }
}
