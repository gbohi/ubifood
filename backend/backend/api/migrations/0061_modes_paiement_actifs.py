from django.db import migrations, models


class Migration(migrations.Migration):
    """Paramètres › Société : activer / désactiver le compte repas et la retenue sur salaire."""

    dependencies = [('api', '0060_role_gestion_badges')]

    operations = [
        migrations.AddField(model_name='parametressociete', name='paiement_compte_actif',
                            field=models.BooleanField(default=True, verbose_name='Paiement par le compte repas')),
        migrations.AddField(model_name='parametressociete', name='paiement_retenue_actif',
                            field=models.BooleanField(default=True, verbose_name='Paiement par retenue sur salaire')),
    ]
