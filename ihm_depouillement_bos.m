function ihm_depouillement_bos()
% IHM_DEPOUILLEMENT_BOS Interface utilisateur simplifiée pour le dépouillement BOS.

fig = uifigure('Name', 'IHM Dépouillement BOS', 'Position', [100 100 620 480]);

uilabel(fig, 'Text', 'IHM DÉPOUILLEMENT BOS', 'FontSize', 18, 'FontWeight', 'bold', ...
        'Position', [20 430 400 30]);

% 1. Tirs multiples ? (Oui / Non)
uilabel(fig, 'Text', '1. Tirs multiples ?', 'Position', [20 385 180 22], 'FontWeight', 'bold');
ddMulti = uidropdown(fig, 'Items', {'NON (1 tir)', 'OUI (plusieurs tirs)'}, ...
                     'Position', [210 385 200 24], 'ValueChangedFcn', @(~,~) maj_ui());

% 2. Dossier frames et fichier .csv de l'essai
uilabel(fig, 'Text', '2. Dossier frames (.tiff) :', 'Position', [20 340 180 22], 'FontWeight', 'bold');
edtDossier = uieditfield(fig, 'text', 'Position', [210 340 310 24]);
uibutton(fig, 'Text', 'Parcourir', 'Position', [528 340 72 24], ...
         'ButtonPushedFcn', @(~,~) choisir_dossier());

uilabel(fig, 'Text', '    Fichier capteurs (.csv) :', 'Position', [20 305 180 22], 'FontWeight', 'bold');
edtCsv = uieditfield(fig, 'text', 'Position', [210 305 310 24]);
uibutton(fig, 'Text', 'Parcourir', 'Position', [528 305 72 24], ...
         'ButtonPushedFcn', @(~,~) choisir_csv());

% 3. Quel tir / quels tirs ?
lblTirs = uilabel(fig, 'Text', '3. Quel tir ? (ex: 1, 2 ou 3)', 'Position', [20 260 190 22], 'FontWeight', 'bold');
edtTirs = uieditfield(fig, 'text', 'Value', '1', 'Position', [210 260 150 24]);
cbTousTirs = uicheckbox(fig, 'Text', 'Tous les tirs dispo', 'Position', [375 260 160 24], ...
                        'Visible', 'off', 'ValueChangedFcn', @(~,~) maj_ui());

% 4. Vidéo récapitulative ?
uilabel(fig, 'Text', '4. Vidéo récapitulative ?', 'Position', [20 215 180 22], 'FontWeight', 'bold');
cbVideo = uicheckbox(fig, 'Text', 'Générer la vidéo (.mp4)', 'Position', [210 215 220 24], 'Value', true);

% 5. Nom de l'essai / du tir (utilisé dans les titres de toutes les figures et graphiques)
uilabel(fig, 'Text', '5. Nom de l''essai / du tir :', 'Position', [20 170 190 22], 'FontWeight', 'bold');
edtNom = uieditfield(fig, 'text', 'Position', [210 170 310 24], ...
                     'Placeholder', 'Ex : Parabole 3 (2g/Face à Face)');

% 6. Cols soniques amont (facultatif) : fixent le débit massique injecté
uilabel(fig, 'Text', '6. Cols amont [mm] :', 'Position', [20 125 190 22], 'FontWeight', 'bold');
edtColCarb = uieditfield(fig, 'text', 'Position', [210 125 120 24], 'Placeholder', 'Ex : 1.2');
edtColComb = uieditfield(fig, 'text', 'Position', [345 125 120 24], 'Placeholder', 'Ex : 1.2');
uilabel(fig, 'Text', '(obligatoires)', 'Position', [475 125 80 22], 'FontStyle', 'italic');

uibutton(fig, 'Text', 'Lancer le dépouillement + Export Excel', ...
         'FontSize', 13, 'FontWeight', 'bold', ...
         'Position', [20 45 580 45], 'ButtonPushedFcn', @(~,~) lancer());

    function maj_ui()
        multi = startsWith(ddMulti.Value, 'OUI');
        if ~multi
            cbTousTirs.Visible = 'off';
            cbTousTirs.Value = false;
            lblTirs.Text = '3. Quel tir ? (ex: 1, 2 ou 3)';
            edtTirs.Enable = 'on';
            val_num = str2double(strtrim(edtTirs.Value));
            if isnan(val_num) || val_num > 3 || val_num < 1
                edtTirs.Value = '1';
            end
        else
            cbTousTirs.Visible = 'on';
            lblTirs.Text = '3. Quels tirs ? (ex: 1,2)';
            edtTirs.Enable = ~cbTousTirs.Value;
        end
    end

        function p = phys_utilisateur()
            p = struct();
            d_c = str2double(strrep(strtrim(edtColCarb.Value), ',', '.'));
            d_o = str2double(strrep(strtrim(edtColComb.Value), ',', '.'));
            if isfinite(d_c) && d_c > 0, p.diamColCarb = d_c; end
            if isfinite(d_o) && d_o > 0, p.diamColComb = d_o; end
        end

    function choisir_dossier()
        d = uigetdir(pwd, 'Choisir le dossier des images .tiff de l''essai');
        if ischar(d)
            edtDossier.Value = d;
        end
    end

    function choisir_csv()
        [f, p] = uigetfile({'*.csv', 'Fichiers CSV (*.csv)'}, 'Choisir le fichier CSV de l''essai');
        if ischar(f)
            edtCsv.Value = fullfile(p, f);
        end
    end

    function lancer()
        dossier_img = strtrim(edtDossier.Value);
        fichier_csv = strtrim(edtCsv.Value);
        if isempty(dossier_img) || ~isfolder(dossier_img)
            uialert(fig, 'Veuillez sélectionner un dossier d''images valide.', 'Dossier manquant');
            return;
        end
        if isempty(strtrim(edtColCarb.Value)) || isempty(strtrim(edtColComb.Value))
            uialert(fig, ['Veuillez renseigner les diamètres des cols soniques amont en mm ' ...
                          '(col carburant et col comburant, ex : 1.2).'], 'Cols amont manquants');
            return;
        end
        if cbTousTirs.Value
            tirs_cibles = [];
        else
            tirs_cibles = str2num(edtTirs.Value); %#ok<ST2NM>
            if isempty(tirs_cibles)
                tirs_cibles = 1;
            end
        end
        dlg = uiprogressdlg(fig, 'Title', 'Dépouillement BOS', ...
                            'Message', 'Traitement en cours (voir la fenêtre de commandes)...', ...
                            'Indeterminate', 'on');
        try
            R = calcul_bos_tir(dossier_img, ...
                'csv', fichier_csv, ...
                'tirs_cibles', tirs_cibles, ...
                'nom_essai', strtrim(edtNom.Value), ...
                'phys', phys_utilisateur(), ...
                'video', cbVideo.Value);
            xlsx_out = export_excel_bos(R);
            close(dlg);
            uialert(fig, sprintf('Traitement terminé.\nEssai : %s\nExcel exporté :\n%s', R.nom, xlsx_out), 'Succès', 'Icon', 'success');
        catch ME
            if isvalid(dlg), close(dlg); end
            uialert(fig, ME.message, 'Erreur pendant le dépouillement');
            rethrow(ME);
        end
    end
end

function info = identifier_parabole(charte, grav_choisie, dossier_img, fichier_csv)
texte_ref = upper([dossier_img ' ' fichier_csv]);
info = struct([]);

has_c1 = contains(texte_ref, 'EVCARB1');
has_c2 = contains(texte_ref, 'EVCARB2');
has_o1 = contains(texte_ref, 'EVCOMB1');
has_o2 = contains(texte_ref, 'EVCOMB2');
has_o3 = contains(texte_ref, 'EVCOMB3');
has_o4 = contains(texte_ref, 'EVCOMB4');

candidats = charte(strcmpi({charte.gravite}, grav_choisie));
for i = 1:numel(candidats)
    ok_c = (~has_c1 && ~has_c2) || ...
           (has_c1 && strcmp(candidats(i).carburant, 'Carburant 1')) || ...
           (has_c2 && strcmp(candidats(i).carburant, 'Carburant 2'));
    ok_o = (~has_o1 && ~has_o2 && ~has_o3 && ~has_o4) || ...
           (has_o1 && strcmp(candidats(i).comburant, 'Comburant 1')) || ...
           (has_o2 && strcmp(candidats(i).comburant, 'Comburant 2')) || ...
           (has_o3 && strcmp(candidats(i).comburant, 'Comburant 3')) || ...
           (has_o4 && strcmp(candidats(i).comburant, 'Comburant 4'));
    if ok_c && ok_o
        info = candidats(i);
        return;
    end
end

tok = regexp(texte_ref, '(?:PARABOLE[_\s-]*)(\d{1,2})', 'tokens', 'once');
if ~isempty(tok)
    num_trouve = str2double(tok{1});
    idx = find([charte.num] == num_trouve, 1);
    if ~isempty(idx)
        info = charte(idx);
    end
end
end

function T = charte_paraboles()
% Charte des paraboles 1 à 30 (gravité, carburant, comburant)
gravs = {'0G','0G','2G','0G','0G', ...
         '2G','0G','0G','2G','0G', ...
         '0G','2G','0G','0G','2G', ...
         '0G','0G','2G','0G','0G', ...
         '2G','0G','0G','2G','0G', ...
         '0G','2G','0G','0G','2G'};
carbs = {'Carburant 2','Carburant 2','Carburant 2','Carburant 1','Carburant 1', ...
         'Carburant 1','Carburant 1','Carburant 1','Carburant 1','Carburant 2', ...
         'Carburant 2','Carburant 2','Carburant 2','Carburant 2','Carburant 2', ...
         'Carburant 1','Carburant 1','Carburant 1','Carburant 1','Carburant 1', ...
         'Carburant 1','Carburant 1','Carburant 2','Carburant 2','Carburant 2', ...
         'Carburant 2','Carburant','Carburant','Carburant','Carburant'};
combs = {'Comburant 4','Comburant 4','Comburant 4','Comburant 4','Comburant 4', ...
         'Comburant 4','Comburant 3','Comburant 3','Comburant 3','Comburant 3', ...
         'Comburant 3','Comburant 3','Comburant 1','Comburant 1','Comburant 1', ...
         'Comburant 1','Comburant 1','Comburant 1','Comburant 3','Comburant 3', ...
         'Comburant 3','Comburant 3','Comburant 4','Comburant 4','Comburant 4', ...
         'Comburant 4','Comburant','Comburant','Comburant','Comburant'};
T = repmat(struct('num', 0, 'gravite', '', 'carburant', '', 'comburant', ''), 1, 30);
for k = 1:30
    T(k) = struct('num', k, 'gravite', gravs{k}, 'carburant', carbs{k}, 'comburant', combs{k});
end
end