 -- 1
DELIMITER //

CREATE TRIGGER prevent_country_change
BEFORE UPDATE ON city
FOR EACH ROW
BEGIN
    IF OLD.CountryCode <> NEW.CountryCode THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'No se permite cambiar el país de una ciudad';
    END IF;
END;
//

DELIMITER ;


update city set CountryCode = 3 where name = 'Herat';

-- 2.
create table if not exists country_intentos (
id int auto_increment primary key,
country_id varchar(3) not null,
country_name varchar(100),
attempt_time timestamp default current_timestamp,
attemp_user varchar(50),
was_successful boolean default false,
foreign key (country_id) references country(Code));


delimiter //

create trigger marcar_exitoso
after delete on country
for each row
BEGIN 
	update country_intentos
	set was_successful = TRUE
	where country_id = old.Code
	order by attempt_time desc
	limit 1;
END;
//

delimiter ;


DELETE FROM country WHERE Code = 'AFG';



-- 3. 

CREATE TABLE IF NOT EXISTS estadisticas_semanales (
    id INT AUTO_INCREMENT PRIMARY KEY,
    total_paises INT,
    poblacion_total INT,
    fecha_actualizacion TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);


DELIMITER //

CREATE PROCEDURE actualizar_estadisticas()
BEGIN
    -- Eliminar estadísticas antiguas
    DELETE FROM estadisticas_semanales;
    
    -- Insertar nuevas estadísticas
    INSERT INTO estadisticas_semanales (total_paises, poblacion_total)
    SELECT COUNT(*), SUM(Population)
    FROM country;
END //

DELIMITER ;


DELIMITER //

CREATE TRIGGER registrar_cambio_paises
AFTER INSERT ON country
FOR EACH ROW
BEGIN
    -- Llamar al procedimiento cuando haya cambios
    CALL actualizar_estadisticas();
END //

DELIMITER ;

-- Crear el mismo trigger para UPDATE y DELETE
DELIMITER //

CREATE TRIGGER registrar_actualizacion_paises
AFTER UPDATE ON country
FOR EACH ROW
BEGIN
    CALL actualizar_estadisticas();
END //

DELIMITER ;

DELIMITER //

CREATE TRIGGER registrar_eliminacion_paises
AFTER DELETE ON country
FOR EACH ROW
BEGIN
    CALL actualizar_estadisticas();
END //

DELIMITER ;


CREATE TABLE control_actualizacion (
    ultima_actualizacion TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO control_actualizacion VALUES (NOW());


DELIMITER //

CREATE EVENT verificar_actualizacion_semanal
ON SCHEDULE EVERY 1 WEEK
DO
BEGIN
    DECLARE ultima_act TIMESTAMP;
    
    SELECT ultima_actualizacion INTO ultima_act 
    FROM control_actualizacion LIMIT 1;
    
    IF TIMESTAMPDIFF(DAY, ultima_act, NOW()) >= 7 THEN
        CALL actualizar_estadisticas();
        UPDATE control_actualizacion SET ultima_actualizacion = NOW();
    END IF;
END //

DELIMITER ;



-- 4. 
DELIMITER //

CREATE TRIGGER prevenir_ciudades_duplicadas
BEFORE INSERT ON city
FOR EACH ROW
BEGIN
    DECLARE ciudad_existente INT;
    
    -- Verificar si ya existe una ciudad con el mismo nombre en el mismo país
    SELECT COUNT(*) INTO ciudad_existente
    FROM city
    WHERE Name = NEW.Name 
    AND CountryCode = NEW.CountryCode;
    
    -- Si existe, generar un error
    IF ciudad_existente > 0 THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'No se puede agregar: ya existe una ciudad con este nombre en el mismo país';
    END IF;
END//

DELIMITER ;



-- 5
ALTER TABLE country 
ADD COLUMN total_ciudades INT DEFAULT 0;

UPDATE country c
SET total_ciudades = (
    SELECT COUNT(*) 
    FROM city 
    WHERE CountryCode = c.Code
);

DELIMITER //

CREATE TRIGGER after_ciudad_insert
AFTER INSERT ON city
FOR EACH ROW
BEGIN
    UPDATE country
    SET total_ciudades = total_ciudades + 1
    WHERE Code = NEW.CountryCode;
END//

DELIMITER ;

DELIMITER //

CREATE TRIGGER after_ciudad_delete
AFTER DELETE ON city
FOR EACH ROW
BEGIN
    UPDATE country
    SET total_ciudades = total_ciudades - 1
    WHERE Code = OLD.CountryCode;
END//

DELIMITER ;


-- 6. 

CREATE TABLE IF NOT EXISTS registro_eliminaciones (
    id INT AUTO_INCREMENT PRIMARY KEY,
    ciudad_id INT,
    nombre_ciudad VARCHAR(35),
    pais_codigo CHAR(3),
    poblacion INT,
    fecha_eliminacion TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    usuario VARCHAR(50) DEFAULT CURRENT_USER()
);

DELIMITER //

CREATE PROCEDURE eliminar_ciudades_pequenas()
BEGIN
    -- Registrar antes de eliminar (con transacción para seguridad)
    START TRANSACTION;
    
    INSERT INTO registro_eliminaciones (ciudad_id, nombre_ciudad, pais_codigo, poblacion)
    SELECT ID, Name, CountryCode, Population
    FROM city
    WHERE Population < 1000;
    
    -- Eliminar las ciudades pequeñas
    DELETE FROM city
    WHERE Population < 1000;
    
    COMMIT;
END //

DELIMITER ;

DELIMITER //

CREATE EVENT limpieza_mensual_ciudades
ON SCHEDULE
    EVERY 1 MONTH
    STARTS TIMESTAMP(DATE_FORMAT(DATE_ADD(CURRENT_DATE, INTERVAL 1 MONTH), '01 03:00:00') -- Primer día del próximo mes a las 3 AM
DO
BEGIN
    CALL eliminar_ciudades_pequenas();
END //

DELIMITER ;


DELIMITER //

CREATE TRIGGER log_country_insert
AFTER INSERT ON country
FOR EACH ROW
BEGIN
    INSERT INTO country_change_log (
        operation_type,
        country_code,
        new_name,
        changed_columns,
        affected_rows
    ) VALUES (
        'INSERT',
        NEW.Code,
        NEW.Name,
        JSON_OBJECT(
            'Continent', NEW.Continent,
            'Region', NEW.Region,
            'Population', NEW.Population,
            'GovernmentForm', NEW.GovernmentForm
        ),
        1
    );
END //

DELIMITER ;

-- 7 
CREATE TABLE IF NOT EXISTS country_change_log (
    log_id INT AUTO_INCREMENT PRIMARY KEY,
    operation_type ENUM('INSERT', 'UPDATE', 'DELETE') NOT NULL,
    country_code VARCHAR(3) NOT NULL,
    old_name VARCHAR(52),
    new_name VARCHAR(52),
    changed_columns JSON,
    user_name VARCHAR(100) DEFAULT CURRENT_USER(),
    change_timestamp TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    affected_rows INT
);

-- 8 

DELIMITER //

CREATE TRIGGER prevenir_reduccion_poblacion
BEFORE UPDATE ON city
FOR EACH ROW
BEGIN
    DECLARE mensaje_error VARCHAR(100);
    
    -- Verificar si la población está siendo reducida en más del 50%
    IF NEW.Population < OLD.Population * 0.5 THEN
        SET mensaje_error = CONCAT('Error: No se puede reducir la población en más del 50% (Actual: ', 
                                 OLD.Population, ', Nuevo: ', NEW.Population, ')');
        
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = mensaje_error;
    END IF;
END//

DELIMITER ;

-- 9

CREATE TABLE IF NOT EXISTS reporte_poblacion_urbana_diario (
    reporte_id INT AUTO_INCREMENT PRIMARY KEY,
    fecha_reporte DATE NOT NULL,
    pais_codigo VARCHAR(3) NOT NULL,
    pais_nombre VARCHAR(52) NOT NULL,
    poblacion_urbana BIGINT NOT NULL,
    ranking INT NOT NULL,
    FOREIGN KEY (pais_codigo) REFERENCES country(Code)
);

-- Procedimiento para generar el reporte
DELIMITER //

CREATE PROCEDURE generar_reporte_poblacion_urbana()
BEGIN
    -- Primero eliminamos cualquier reporte del día actual (para evitar duplicados)
    DELETE FROM reporte_poblacion_urbana_diario 
    WHERE fecha_reporte = CURRENT_DATE;
    
    -- Insertamos los 10 países con mayor población urbana
    INSERT INTO reporte_poblacion_urbana_diario (
        fecha_reporte,
        pais_codigo,
        pais_nombre,
        poblacion_urbana,
        ranking
    )
    SELECT 
        CURRENT_DATE,
        c.Code,
        c.Name,
        SUM(ci.Population) AS poblacion_urbana,
        RANK() OVER (ORDER BY SUM(ci.Population) DESC) AS ranking
    FROM 
        country c
    JOIN 
        city ci ON c.Code = ci.CountryCode
    GROUP BY 
        c.Code, c.Name
    ORDER BY 
        poblacion_urbana DESC
    LIMIT 10;
END //

DELIMITER ;

-- Evento programado diariamente
DELIMITER //

CREATE EVENT evento_reporte_diario_poblacion
ON SCHEDULE
    EVERY 1 DAY
    STARTS TIMESTAMP(CURRENT_DATE, '23:30:00') -- Se ejecuta cada día a las 11:30 PM
DO
BEGIN
    CALL generar_reporte_poblacion_urbana();
END //

DELIMITER ;
 


-- 10 

DELIMITER //

CREATE TRIGGER prevenir_eliminacion_paises_con_ciudades
BEFORE DELETE ON country
FOR EACH ROW
BEGIN
    DECLARE total_ciudades INT;
    
    -- Contar ciudades asociadas al país
    SELECT COUNT(*) INTO total_ciudades
    FROM city
    WHERE CountryCode = OLD.Code;
    
    -- Si hay ciudades, prevenir la eliminación
    IF total_ciudades > 0 THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = CONCAT('No se puede eliminar el país "', OLD.Name, 
                                '" (', OLD.Code, ') porque tiene ', 
                                total_ciudades, ' ciudades registradas.');
    END IF;
END //

DELIMITER ;