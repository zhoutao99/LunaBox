import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/core/vault_controller.dart';

void main() {
  test(
    'controller enforces three-level categories and promotes children',
    () async {
      final controller = VaultController();
      await controller.initialize();
      await controller.createVault('correct horse battery staple');

      await controller.addCategory('工作');
      final root = controller.snapshot!.categories.single;
      await controller.addCategory('项目', parentId: root.id);
      final child = controller.snapshot!.categories.last;
      await controller.addCategory('后端', parentId: child.id);
      final grandchild = controller.snapshot!.categories.last;

      expect(controller.snapshot!.categoryDepth(grandchild.id), 3);
      expect(controller.snapshot!.categoryPath(grandchild.id), '工作 / 项目 / 后端');
      await expectLater(
        controller.addCategory('第四级', parentId: grandchild.id),
        throwsA(anything),
      );

      await controller.deleteCategory(child.id);
      expect(
        controller.snapshot!.categoryById(grandchild.id)?.parentId,
        root.id,
      );
      await controller.moveCategory(grandchild.id);
      expect(
        controller.snapshot!.categoryById(grandchild.id)?.parentId,
        isNull,
      );
    },
  );
}
